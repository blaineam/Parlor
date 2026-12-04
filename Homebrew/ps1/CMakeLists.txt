# SPDX-License-Identifier: AGPL-3.0-or-later
cmake_minimum_required(VERSION 3.21)
project(tidebeat LANGUAGES C ASM VERSION 1.0.0)
psn00bsdk_add_executable(tidebeat GPREL main.c ../games/tidebeat.c ../games/synth.c)
target_compile_definitions(tidebeat PRIVATE PG_PS1)
target_include_directories(tidebeat PRIVATE ../games)
psn00bsdk_add_cd_image(iso tidebeat iso.xml DEPENDS tidebeat system.cnf)
