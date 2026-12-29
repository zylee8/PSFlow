cmake_minimum_required(VERSION 3.15)
project(PSFlowCore C)
set(CORE "${DEPS}/chiaki/lib")
set(TP "${DEPS}/chiaki/third-party")
set(CHIAKI_LIB_ENABLE_OPUS ON)
set(CHIAKI_LIB_ENABLE_PI_DECODER OFF)
set(CHIAKI_LIB_ENABLE_FFMPEG_DECODER OFF)
configure_file("${CORE}/config.h.in" "${CMAKE_CURRENT_BINARY_DIR}/include/chiaki/config.h")
# Build the pinned upstream library unmodified, excluding the optional FFmpeg,
# Pi and test clients. Decoding is performed by Apple's VideoToolbox instead.
file(GLOB CSOURCES "${CORE}/src/*.c" "${CORE}/src/remote/*.c")
list(FILTER CSOURCES EXCLUDE REGEX "/(ffmpegdecoder|pidecoder|holepunch-test)\\.c$")
set(GFSRC gf gf_wgen gf_w4 gf_w8 gf_w16 gf_w32 gf_w64 gf_w128 gf_rand gf_general gf_cpu)
set(JRSRC galois jerasure reed_sol cauchy liberation)
foreach(S IN LISTS GFSRC)
  list(APPEND CSOURCES "${TP}/gf-complete/src/${S}.c")
endforeach()
foreach(S IN LISTS JRSRC)
  list(APPEND CSOURCES "${TP}/jerasure/src/${S}.c")
endforeach()
add_library(ChiakiCore STATIC ${CSOURCES}
  "${GEN}/takion.pb.c"
  "${TP}/nanopb/pb_common.c" "${TP}/nanopb/pb_decode.c" "${TP}/nanopb/pb_encode.c")
target_include_directories(ChiakiCore PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/include" "${CORE}/include"
  "${DEPS}/openssl/include" "${DEPS}/local/include" "${TP}/gf-complete/include" "${TP}/jerasure/include"
  "${TP}/nanopb" "${GEN}")
target_compile_definitions(ChiakiCore PRIVATE PB_C99_STATIC_ASSERT CHIAKI_VERSION_MAJOR=1 CHIAKI_VERSION_MINOR=10 CHIAKI_VERSION_PATCH=1 CHIAKI_VERSION="1.10.1")
set_target_properties(ChiakiCore PROPERTIES C_STANDARD 11)
if(APPLE AND CMAKE_C_COMPILER_ID MATCHES "Clang")
    target_compile_options(ChiakiCore PRIVATE "-ffile-prefix-map=${DEPS}=third-party")
endif()
