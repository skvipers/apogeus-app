cmake_minimum_required(VERSION 3.14)
project(apogeus_vad LANGUAGES C)

# BSD-3-Clause WebRTC VAD from https://github.com/dpirch/libfvad
# Revision 532ab666c20d3cfda38bca63abbb0f152706c369. Source and notices are vendored for offline builds.
file(GLOB fvad_dsp CONFIGURE_DEPENDS libfvad/src/signal_processing/*.c libfvad/src/vad/*.c)
add_library(apogeus_vad SHARED libfvad/src/fvad.c ${fvad_dsp})
set_target_properties(apogeus_vad PROPERTIES C_STANDARD 11 C_STANDARD_REQUIRED ON WINDOWS_EXPORT_ALL_SYMBOLS ON)
if(ANDROID)
  target_link_options(apogeus_vad PRIVATE "-Wl,-z,max-page-size=16384")
endif()
