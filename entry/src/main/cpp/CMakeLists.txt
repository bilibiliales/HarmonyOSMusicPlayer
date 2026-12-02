cmake_minimum_required(VERSION 3.5.0)
project(music_effects)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_library(music_effects SHARED audio_effects.cpp)
target_compile_options(music_effects PRIVATE -Wall -Wextra -Werror=return-type)
target_link_libraries(music_effects PUBLIC libace_napi.z.so libohaudiosuite.so
    libnative_media_core.so libnative_media_avsource.so libnative_media_avdemuxer.so
    libnative_media_acodec.so libnative_media_codecbase.so)
