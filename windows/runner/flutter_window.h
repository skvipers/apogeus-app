#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <mmsystem.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      audio_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      auth_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      files_channel_;

  struct PendingDirPickerRequest {
    std::wstring title;
    std::wstring initial_dir;
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  };
  std::unique_ptr<PendingDirPickerRequest> pending_dir_request_;
  bool dir_picker_open_ = false;

  void RegisterAudioChannel();
  void RegisterAuthChannel();
  void RegisterFilesChannel();
  void RunPendingDirectoryPicker(HWND hwnd);
  void ToggleFullscreen();
  static void CALLBACK WaveInProc(HWAVEIN hwi, UINT uMsg, DWORD_PTR dwInstance,
                                  DWORD_PTR dwParam1, DWORD_PTR dwParam2);
  void StopAudioCapture(bool discard);
  bool WriteWavFile(const std::string& utf8_path, std::string* err_out);

  bool is_fullscreen_ = false;
  std::atomic<bool> is_recording_{false};
  HWAVEIN wave_in_ = nullptr;
  int next_live_buffer_ = 0;
  static constexpr int kWaveBuffers = 4;
  static constexpr size_t kWaveBufferBytes = 4096;
  WAVEHDR wave_headers_[kWaveBuffers]{};
  std::vector<char> wave_bufs_[kWaveBuffers];
  std::mutex pcm_mutex_;
  std::vector<uint8_t> pcm_data_;
  WINDOWPLACEMENT saved_placement_{sizeof(WINDOWPLACEMENT)};
  DWORD saved_style_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
