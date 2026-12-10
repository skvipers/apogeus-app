#include "flutter_window.h"

#include <UserConsentVerifierInterop.h>
#include <mmsystem.h>
#include <roapi.h>
#include <shobjidl.h>
#include <windows.foundation.h>
#include <windows.security.credentials.ui.h>
#include <wrl.h>
#include <wrl/wrappers/corewrappers.h>

#include <memory>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterAudioChannel();
  RegisterAuthChannel();
  RegisterFilesChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  StopAudioCapture(true);
  pending_dir_request_.reset();
  audio_channel_ = nullptr;
  auth_channel_ = nullptr;
  files_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

namespace {
std::string WaveErrorMessage(MMRESULT err) {
  wchar_t wbuf[256]{};
  if (waveInGetErrorTextW(err, wbuf, 256) == MMSYSERR_NOERROR) {
    return Utf8FromUtf16(wbuf) + " (code " + std::to_string(err) + ")";
  }
  return "WinMM error " + std::to_string(err);
}
}  // namespace

void CALLBACK FlutterWindow::WaveInProc(HWAVEIN hwi, UINT uMsg,
                                        DWORD_PTR dwInstance,
                                        DWORD_PTR dwParam1,
                                        DWORD_PTR /*dwParam2*/) {
  if (uMsg != WIM_DATA) return;
  auto* self = reinterpret_cast<FlutterWindow*>(dwInstance);
  auto* hdr = reinterpret_cast<WAVEHDR*>(dwParam1);
  if (!self || !hdr) return;
  if (hdr->dwBytesRecorded > 0) {
    std::lock_guard<std::mutex> lock(self->pcm_mutex_);
    // Cap at ~20 MB (~10 minutes of 16 kHz mono 16-bit PCM).
    if (self->pcm_data_.size() < 20 * 1024 * 1024) {
      const auto* bytes = reinterpret_cast<const uint8_t*>(hdr->lpData);
      self->pcm_data_.insert(self->pcm_data_.end(), bytes,
                             bytes + hdr->dwBytesRecorded);
    }
  }
  if (self->is_recording_.load()) {
    waveInAddBuffer(hwi, hdr, sizeof(WAVEHDR));
  }
}

void FlutterWindow::StopAudioCapture(bool discard) {
  is_recording_.store(false);
  if (wave_in_) {
    waveInStop(wave_in_);
    waveInReset(wave_in_);
    for (int i = 0; i < kWaveBuffers; ++i) {
      if (wave_headers_[i].dwFlags & WHDR_PREPARED) {
        waveInUnprepareHeader(wave_in_, &wave_headers_[i], sizeof(WAVEHDR));
      }
      wave_headers_[i] = WAVEHDR{};
    }
    waveInClose(wave_in_);
    wave_in_ = nullptr;
  }
  if (discard) {
    std::lock_guard<std::mutex> lock(pcm_mutex_);
    pcm_data_.clear();
  }
}

bool FlutterWindow::WriteWavFile(const std::string& utf8_path,
                                 std::string* err_out) {
  std::vector<uint8_t> pcm;
  {
    std::lock_guard<std::mutex> lock(pcm_mutex_);
    pcm.swap(pcm_data_);
  }
  int wlen =
      MultiByteToWideChar(CP_UTF8, 0, utf8_path.c_str(), -1, nullptr, 0);
  if (wlen <= 1) {
    if (err_out) *err_out = "Invalid output path";
    return false;
  }
  std::wstring wpath(wlen - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8_path.c_str(), -1, &wpath[0], wlen);
  HANDLE fh = CreateFileW(wpath.c_str(), GENERIC_WRITE, 0, nullptr,
                          CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (fh == INVALID_HANDLE_VALUE) {
    if (err_out) {
      *err_out = "CreateFileW failed (" + std::to_string(GetLastError()) + ")";
    }
    return false;
  }
  const uint32_t data_size = static_cast<uint32_t>(pcm.size());
  const uint32_t riff_size = 36 + data_size;
  const uint32_t fmt_size = 16;
  const uint16_t audio_fmt = 1;
  const uint16_t channels = 1;
  const uint32_t sample_rate = 16000;
  const uint16_t bits_per_sample = 16;
  const uint16_t block_align = channels * (bits_per_sample / 8);
  const uint32_t byte_rate = sample_rate * block_align;

  uint8_t header[44];
  memcpy(header + 0, "RIFF", 4);
  memcpy(header + 4, &riff_size, 4);
  memcpy(header + 8, "WAVE", 4);
  memcpy(header + 12, "fmt ", 4);
  memcpy(header + 16, &fmt_size, 4);
  memcpy(header + 20, &audio_fmt, 2);
  memcpy(header + 22, &channels, 2);
  memcpy(header + 24, &sample_rate, 4);
  memcpy(header + 28, &byte_rate, 4);
  memcpy(header + 32, &block_align, 2);
  memcpy(header + 34, &bits_per_sample, 2);
  memcpy(header + 36, "data", 4);
  memcpy(header + 40, &data_size, 4);

  DWORD written = 0;
  BOOL ok = WriteFile(fh, header, sizeof(header), &written, nullptr) &&
            written == sizeof(header);
  if (ok && !pcm.empty()) {
    DWORD pcm_written = 0;
    ok = WriteFile(fh, pcm.data(), data_size, &pcm_written, nullptr) &&
         pcm_written == data_size;
  }
  CloseHandle(fh);
  if (!ok && err_out) {
    *err_out = "WriteFile failed (" + std::to_string(GetLastError()) + ")";
  }
  return ok == TRUE;
}

void FlutterWindow::RegisterAudioChannel() {
  audio_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "apogeus/audio",
          &flutter::StandardMethodCodec::GetInstance());
  audio_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const bool live = call.method_name() == "startLive";
        if (call.method_name() == "inputs") {
          flutter::EncodableMap devices;
          for (UINT id = 0; id < waveInGetNumDevs(); ++id) {
            WAVEINCAPSW caps{};
            if (waveInGetDevCapsW(id, &caps, sizeof(caps)) == MMSYSERR_NOERROR) {
              devices[flutter::EncodableValue(static_cast<int>(id))] =
                  flutter::EncodableValue(Utf8FromUtf16(caps.szPname));
            }
          }
          result->Success(flutter::EncodableValue(devices));
        } else if (call.method_name() == "start" || live) {
          StopAudioCapture(true);
          if (waveInGetNumDevs() == 0) {
            result->Error("mic_not_found", "Микрофон не найден");
            return;
          }
          WAVEFORMATEX fmt{};
          fmt.wFormatTag = WAVE_FORMAT_PCM;
          fmt.nChannels = 1;
          fmt.nSamplesPerSec = 16000;
          fmt.wBitsPerSample = 16;
          fmt.nBlockAlign = fmt.nChannels * (fmt.wBitsPerSample / 8);
          fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;

          UINT device = WAVE_MAPPER;
          if (live && call.arguments()) {
            const auto* id = std::get_if<int32_t>(call.arguments());
            if (id && *id >= 0) device = static_cast<UINT>(*id);
          }
          next_live_buffer_ = 0;
          MMRESULT mr = waveInOpen(
              &wave_in_, device, &fmt,
              live ? 0 : reinterpret_cast<DWORD_PTR>(&FlutterWindow::WaveInProc),
              live ? 0 : reinterpret_cast<DWORD_PTR>(this),
              live ? CALLBACK_NULL : CALLBACK_FUNCTION);
          if (mr != MMSYSERR_NOERROR) {
            wave_in_ = nullptr;
            result->Error("mic_open_failed", WaveErrorMessage(mr));
            return;
          }
          is_recording_.store(true);
          const size_t buffer_bytes = live ? 1280 : kWaveBufferBytes;  // 40 ms for live calls
          for (int i = 0; i < kWaveBuffers; ++i) {
            wave_bufs_[i].assign(buffer_bytes, 0);
            wave_headers_[i] = WAVEHDR{};
            wave_headers_[i].lpData = wave_bufs_[i].data();
            wave_headers_[i].dwBufferLength =
                static_cast<DWORD>(buffer_bytes);
            mr = waveInPrepareHeader(wave_in_, &wave_headers_[i],
                                     sizeof(WAVEHDR));
            if (mr == MMSYSERR_NOERROR) {
              mr = waveInAddBuffer(wave_in_, &wave_headers_[i],
                                   sizeof(WAVEHDR));
            }
            if (mr != MMSYSERR_NOERROR) {
              StopAudioCapture(true);
              result->Error("mic_buffer_failed", WaveErrorMessage(mr));
              return;
            }
          }
          mr = waveInStart(wave_in_);
          if (mr != MMSYSERR_NOERROR) {
            StopAudioCapture(true);
            result->Error("mic_record_failed", WaveErrorMessage(mr));
            return;
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "readPcm") {
          std::vector<uint8_t> chunk;
          // Live capture drains the WinMM queue on the platform thread. Never
          // call a wave function from inside a driver callback in this mode.
          for (int i = 0; wave_in_ && i < kWaveBuffers; ++i) {
            auto& hdr = wave_headers_[next_live_buffer_];
            if (!(hdr.dwFlags & WHDR_DONE)) break;
            const auto* data = reinterpret_cast<const uint8_t*>(hdr.lpData);
            chunk.insert(chunk.end(), data, data + hdr.dwBytesRecorded);
            hdr.dwBytesRecorded = 0;
            const auto err = waveInAddBuffer(wave_in_, &hdr, sizeof(hdr));
            if (err != MMSYSERR_NOERROR) {
              StopAudioCapture(true);
              result->Error("mic_buffer_failed", WaveErrorMessage(err));
              return;
            }
            next_live_buffer_ = (next_live_buffer_ + 1) % kWaveBuffers;
          }
          result->Success(flutter::EncodableValue(std::move(chunk)));
        } else if (call.method_name() == "stop") {
          if (!wave_in_ && !is_recording_.load()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          std::string path;
          if (args) {
            auto it = args->find(flutter::EncodableValue("path"));
            if (it != args->end()) {
              if (const auto* s = std::get_if<std::string>(&it->second)) {
                path = *s;
              }
            }
          }
          StopAudioCapture(false);
          if (!path.empty()) {
            std::string err_msg;
            if (!WriteWavFile(path, &err_msg)) {
              result->Error("mic_save_failed", err_msg);
              return;
            }
          } else {
            std::lock_guard<std::mutex> lock(pcm_mutex_);
            pcm_data_.clear();
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "cancel") {
          StopAudioCapture(true);
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::RegisterAuthChannel() {
  using Microsoft::WRL::Callback;
  using Microsoft::WRL::ComPtr;
  using Microsoft::WRL::Wrappers::HString;
  using Microsoft::WRL::Wrappers::HStringReference;
  using ABI::Windows::Foundation::AsyncStatus;
  using ABI::Windows::Foundation::IAsyncOperation;
  using ABI::Windows::Foundation::IAsyncOperationCompletedHandler;
  using ABI::Windows::Security::Credentials::UI::UserConsentVerificationResult;
  using ABI::Windows::Security::Credentials::UI::
      UserConsentVerificationResult_Verified;

  auth_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "apogeus/auth",
          &flutter::StandardMethodCodec::GetInstance());
  auth_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "verifyUser") {
          result->NotImplemented();
          return;
        }
        HWND hwnd = GetHandle();
        if (!hwnd) {
          result->Error("no_window", "Window handle unavailable");
          return;
        }
        std::wstring prompt = L"Вход в Apogeus";
        if (const auto* args =
                std::get_if<flutter::EncodableMap>(call.arguments())) {
          auto it = args->find(flutter::EncodableValue("message"));
          if (it != args->end()) {
            if (const auto* s = std::get_if<std::string>(&it->second)) {
              int wlen = MultiByteToWideChar(CP_UTF8, 0, s->c_str(), -1,
                                             nullptr, 0);
              if (wlen > 1) {
                prompt.assign(wlen - 1, L'\0');
                MultiByteToWideChar(CP_UTF8, 0, s->c_str(), -1, &prompt[0],
                                    wlen);
              }
            }
          }
        }
        SetForegroundWindow(hwnd);
        ComPtr<IUserConsentVerifierInterop> interop;
        HRESULT hr = ABI::Windows::Foundation::GetActivationFactory(
            HStringReference(
                RuntimeClass_Windows_Security_Credentials_UI_UserConsentVerifier)
                .Get(),
            &interop);
        if (FAILED(hr) || !interop) {
          result->Error("winhello_unavailable",
                        "UserConsentVerifierInterop unavailable");
          return;
        }
        HString msg;
        msg.Set(prompt.c_str());
        ComPtr<IAsyncOperation<UserConsentVerificationResult>> op;
        hr = interop->RequestVerificationForWindowAsync(hwnd, msg.Get(),
                                                        IID_PPV_ARGS(&op));
        if (FAILED(hr) || !op) {
          result->Error("winhello_failed",
                        "RequestVerificationForWindowAsync failed");
          return;
        }
        auto shared_result = std::shared_ptr<
            flutter::MethodResult<flutter::EncodableValue>>(std::move(result));
        auto handler = Callback<
            IAsyncOperationCompletedHandler<UserConsentVerificationResult>>(
            [shared_result, hwnd](
                IAsyncOperation<UserConsentVerificationResult>* async_op,
                AsyncStatus status) -> HRESULT {
              if (status != AsyncStatus::Completed) {
                PostMessage(hwnd, WM_APP + 101, 0, 0);
                shared_result->Success(flutter::EncodableValue(false));
                return S_OK;
              }
              UserConsentVerificationResult res{};
              HRESULT rhr = async_op->GetResults(&res);
              bool ok = SUCCEEDED(rhr) &&
                        res == UserConsentVerificationResult_Verified;
              PostMessage(hwnd, WM_APP + 101, 0, 0);
              shared_result->Success(flutter::EncodableValue(ok));
              return S_OK;
            });
        hr = op->put_Completed(handler.Get());
        if (FAILED(hr)) {
          shared_result->Error("winhello_callback_failed",
                               "put_Completed failed");
        }
      });
}

namespace {
std::wstring Utf8ToWideString(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int wlen = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (wlen <= 1) return L"";
  std::wstring out(static_cast<size_t>(wlen - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, &out[0], wlen);
  return out;
}

std::string WideToUtf8String(const wchar_t* wide) {
  if (!wide || !*wide) return "";
  int len = WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr,
                                nullptr);
  if (len <= 1) return "";
  std::string out(static_cast<size_t>(len - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide, -1, &out[0], len, nullptr, nullptr);
  return out;
}
}  // namespace

void FlutterWindow::RegisterFilesChannel() {
  files_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "apogeus/files",
          &flutter::StandardMethodCodec::GetInstance());
  files_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "pickDirectory") {
          result->NotImplemented();
          return;
        }
        HWND hwnd = GetHandle();
        if (!hwnd) {
          result->Error("no_window", "Window handle unavailable");
          return;
        }
        if (dir_picker_open_ || pending_dir_request_) {
          result->Error("picker_busy", "Окно выбора папки уже открыто");
          return;
        }
        auto req = std::make_unique<PendingDirPickerRequest>();
        req->title = L"Выберите папку проекта";
        if (const auto* args =
                std::get_if<flutter::EncodableMap>(call.arguments())) {
          auto title_it = args->find(flutter::EncodableValue("dialogTitle"));
          if (title_it != args->end()) {
            if (const auto* s = std::get_if<std::string>(&title_it->second)) {
              if (!s->empty()) {
                req->title = Utf8ToWideString(*s);
              }
            }
          }
          auto dir_it = args->find(flutter::EncodableValue("initialDirectory"));
          if (dir_it != args->end()) {
            if (const auto* s = std::get_if<std::string>(&dir_it->second)) {
              if (!s->empty()) {
                req->initial_dir = Utf8ToWideString(*s);
              }
            }
          }
        }
        req->result = std::move(result);
        pending_dir_request_ = std::move(req);
        PostMessage(hwnd, WM_APP + 102, 0, 0);
      });
}

void FlutterWindow::RunPendingDirectoryPicker(HWND hwnd) {
  auto req = std::move(pending_dir_request_);
  if (!req || !req->result) return;

  dir_picker_open_ = true;
  bool ok = false;
  bool cancelled = false;
  std::string selected_path;
  std::string error_msg;

  {
    Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
    HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
    if (FAILED(hr) || !dialog) {
      error_msg = "CoCreateInstance(IFileOpenDialog) failed";
    } else {
      DWORD options = 0;
      hr = dialog->GetOptions(&options);
      if (SUCCEEDED(hr)) {
        hr = dialog->SetOptions(options | FOS_PICKFOLDERS |
                                FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR |
                                FOS_PATHMUSTEXIST);
      }
      if (SUCCEEDED(hr) && !req->title.empty()) {
        dialog->SetTitle(req->title.c_str());
      }
      if (SUCCEEDED(hr) && !req->initial_dir.empty()) {
        Microsoft::WRL::ComPtr<IShellItem> folder;
        if (SUCCEEDED(SHCreateItemFromParsingName(req->initial_dir.c_str(),
                                                  nullptr,
                                                  IID_PPV_ARGS(&folder))) &&
            folder) {
          dialog->SetFolder(folder.Get());
        }
      }
      if (SUCCEEDED(hr)) {
        hr = dialog->Show(hwnd);
        if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
          ok = true;
          cancelled = true;
        } else if (SUCCEEDED(hr)) {
          Microsoft::WRL::ComPtr<IShellItem> item;
          hr = dialog->GetResult(&item);
          if (SUCCEEDED(hr) && item) {
            PWSTR raw_path = nullptr;
            hr = item->GetDisplayName(SIGDN_FILESYSPATH, &raw_path);
            if (SUCCEEDED(hr) && raw_path) {
              selected_path = WideToUtf8String(raw_path);
              CoTaskMemFree(raw_path);
              ok = true;
            } else {
              error_msg = "GetDisplayName failed";
            }
          } else {
            error_msg = "GetResult failed";
          }
        } else {
          error_msg = "IFileOpenDialog::Show failed";
        }
      } else {
        error_msg = "SetOptions failed";
      }
    }
  }

  dir_picker_open_ = false;
  if (!flutter_controller_) return;
  if (IsWindow(hwnd)) {
    PostMessage(hwnd, WM_APP + 101, 0, 0);
  }

  if (ok) {
    if (cancelled || selected_path.empty()) {
      req->result->Success(flutter::EncodableValue());
    } else {
      req->result->Success(flutter::EncodableValue(selected_path));
    }
  } else {
    req->result->Error("picker_failed", error_msg);
  }
}

void FlutterWindow::ToggleFullscreen() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  if (!is_fullscreen_) {
    saved_style_ = static_cast<DWORD>(GetWindowLong(hwnd, GWL_STYLE));
    saved_placement_.length = sizeof(WINDOWPLACEMENT);
    if (GetWindowPlacement(hwnd, &saved_placement_)) {
      MONITORINFO mi{sizeof(MONITORINFO)};
      if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY),
                         &mi)) {
        SetWindowLong(hwnd, GWL_STYLE, saved_style_ & ~WS_OVERLAPPEDWINDOW);
        SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                     mi.rcMonitor.right - mi.rcMonitor.left,
                     mi.rcMonitor.bottom - mi.rcMonitor.top,
                     SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
        is_fullscreen_ = true;
      }
    }
  } else {
    SetWindowLong(hwnd, GWL_STYLE, saved_style_ | WS_OVERLAPPEDWINDOW);
    SetWindowPlacement(hwnd, &saved_placement_);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
    is_fullscreen_ = false;
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_APP + 101) {
    // Restore Win32 keyboard focus to the child Flutter view after Windows Hello
    // (or other system modal UI) closes, otherwise text input stays stuck until
    // the user switches to another app and back.
    SetForegroundWindow(hwnd);
    if (flutter_controller_ && flutter_controller_->view()) {
      HWND view_hwnd = flutter_controller_->view()->GetNativeWindow();
      SetFocus(nullptr);
      SetFocus(view_hwnd);
    }
    return 0;
  }
  if (message == WM_APP + 102) {
    RunPendingDirectoryPicker(hwnd);
    return 0;
  }
  if (message == WM_SETFOCUS) {
    if (!dir_picker_open_ && flutter_controller_ &&
        flutter_controller_->view()) {
      SetFocus(flutter_controller_->view()->GetNativeWindow());
      return 0;
    }
  }
  if (message == WM_ACTIVATE) {
    if (!dir_picker_open_ && LOWORD(wparam) != WA_INACTIVE &&
        flutter_controller_ && flutter_controller_->view()) {
      SetFocus(flutter_controller_->view()->GetNativeWindow());
    }
  }
  if (message == WM_KEYDOWN && wparam == VK_F11 &&
      (lparam & (1 << 30)) == 0) {
    ToggleFullscreen();
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
