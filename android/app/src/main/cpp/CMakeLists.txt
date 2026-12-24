cmake_minimum_required(VERSION 3.22.1)
project(omao_import_fs C)

add_library(omao_import_fs SHARED
    ../../../../../native/import_fs/anchored_fs.c
    ../../../../../native/import_fs/android_jni.c)
set_target_properties(omao_import_fs PROPERTIES C_STANDARD 11 C_STANDARD_REQUIRED YES)
target_compile_definitions(omao_import_fs PRIVATE _GNU_SOURCE)
target_compile_options(omao_import_fs PRIVATE -Wall -Wextra -Werror)
