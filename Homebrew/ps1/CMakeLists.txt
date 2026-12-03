# SPDX-License-Identifier: AGPL-3.0-or-later
cmake_minimum_required(VERSION 3.21)
project(glimmer_dash LANGUAGES C ASM VERSION 1.0.0)
psn00bsdk_add_executable(glimmer GPREL main.c ../glimmer/game.c ../glimmer/synth.c)
target_compile_definitions(glimmer PRIVATE GD_PS1)
psn00bsdk_add_cd_image(iso glimmer iso.xml DEPENDS glimmer system.cnf)
