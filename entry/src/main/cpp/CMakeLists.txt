cmake_minimum_required(VERSION 3.16)
project(macshare)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
add_subdirectory(third_party/fdk-aac)

set(RDP_PREBUILT_DIR "${CMAKE_CURRENT_SOURCE_DIR}/third_party/rdp_prebuilt")

add_library(macshare SHARED
    crypto_primitives.cpp
    srtp_enc1103.cpp
    rtp_depacketizer.cpp
    media_offer.cpp
    audio_player.cpp
    apple_hp_client.cpp
    ssh_client.cpp
    sftp_client.cpp
    rdp_client.cpp
    hw_decoder.cpp
    xcomponent_bridge.cpp
    napi_init.cpp
)

target_include_directories(macshare PRIVATE
    "${RDP_PREBUILT_DIR}/include"
    "${RDP_PREBUILT_DIR}/include/freerdp2"
    "${RDP_PREBUILT_DIR}/include/winpr2"
)

target_compile_definitions(macshare PRIVATE __OHOS__=1 HAVE_FDK_AAC=1)
target_compile_options(macshare PRIVATE -O3)

target_link_libraries(macshare PUBLIC
    fdk-aac
    "${RDP_PREBUILT_DIR}/lib/libfreerdp-client2.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librdpdr-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libdrive-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librdpsnd-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librdpsnd-client-fake.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libcliprdr-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libdrdynvc-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libdisp-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librdpgfx-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librdpei-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libainput-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libecho-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libencomsp-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libgeometry-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librail-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/librdp2tcp-client.a"
    "${RDP_PREBUILT_DIR}/lib/freerdp2/libremdesk-client.a"
    "${RDP_PREBUILT_DIR}/lib/libfreerdp2.a"
    "${RDP_PREBUILT_DIR}/lib/libwinpr2.a"
    "${RDP_PREBUILT_DIR}/lib/libssl.a"
    "${RDP_PREBUILT_DIR}/lib/libcrypto.a"
    libace_napi.z.so
    libace_ndk.z.so
    libnative_window.so
    libnative_media_vdec.so
    libnative_media_codecbase.so
    libnative_media_core.so
    libohaudio.so
    libhilog_ndk.z.so
    libz.so
    m
    dl
)
