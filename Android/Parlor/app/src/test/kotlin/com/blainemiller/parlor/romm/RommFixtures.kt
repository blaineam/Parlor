// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

/** JSON written by hand from RomM's own response schemas (backend/endpoints/responses, the .py files); see docs/ROMM.md. Same shapes as the Apple tests. */
object RommFixtures {
    const val HEARTBEAT = """{"SYSTEM":{"VERSION":"2.3.1","SHOW_SETUP_WIZARD":false},"METADATA_SOURCES":{"ANY_SOURCE_ENABLED":true}}"""
    const val TOKEN = """{"access_token":"AT-1","refresh_token":"RT-1","token_type":"bearer","expires":900,"refresh_expires":604800}"""
    const val TOKEN2 = """{"access_token":"AT-2","refresh_token":"RT-2","token_type":"bearer","expires":900,"refresh_expires":604800}"""

    val PLATFORMS = """
    [
      {"id":1,"slug":"snes","fs_slug":"snes","name":"Super Nintendo Entertainment System","custom_name":null,"rom_count":3,"is_unidentified":false,"missing_from_fs":false,"firmware":[]},
      {"id":2,"slug":"psx","fs_slug":"PS1","name":"PlayStation","custom_name":"PS One","rom_count":2,"missing_from_fs":false},
      {"id":3,"slug":"dc","fs_slug":"dc","name":"Dreamcast","custom_name":null,"rom_count":9,"missing_from_fs":false},
      {"id":4,"slug":"gba","fs_slug":"gba","name":"Game Boy Advance","custom_name":null,"rom_count":0,"missing_from_fs":false},
      {"id":5,"slug":"nes","fs_slug":"nes","name":"Nintendo Entertainment System","custom_name":null,"rom_count":4,"missing_from_fs":true},
      {"id":6,"slug":"gb","fs_slug":"gb","name":"Game Boy","custom_name":null,"rom_count":1,"missing_from_fs":false}
    ]
    """.trimIndent()

    /** A page: one single file, one multi-disc game with files, one with a null name, one physical-only entry. */
    val ROMS_PAGE = """
    {"items":[
      {"id":101,"name":"Super Mario World","fs_name":"Super Mario World (USA).sfc","fs_name_no_tags":"Super Mario World","fs_name_no_ext":"Super Mario World (USA)","fs_extension":"sfc","fs_size_bytes":524288,
       "platform_id":1,"platform_slug":"snes","platform_display_name":"Super Nintendo Entertainment System","summary":"Mario rides Yoshi.",
       "path_cover_small":"/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00","path_cover_large":"/assets/romm/resources/roms/1/101/cover/big.webp?ts=2026-01-01 10:00:00","url_cover":"https://images.igdb.com/x.jpg",
       "regions":["USA"],"languages":["en"],"metadatum":{"genres":["Platform"],"companies":["Nintendo"],"first_release_date":657158400,"average_rating":91.2,"player_count":"1-2"},
       "has_simple_single_file":true,"has_nested_single_file":false,"has_multiple_files":false,"has_file_on_disk":true,"is_physical":false,"is_metadata_only":false,"missing_from_fs":false,
       "files":[{"id":5001,"rom_id":101,"file_name":"Super Mario World (USA).sfc","file_size_bytes":524288,"missing_from_fs":false}]},
      {"id":102,"name":"Final Fantasy VII","fs_name":"Final Fantasy VII (USA)","fs_name_no_ext":"Final Fantasy VII (USA)","fs_extension":"","fs_size_bytes":2000000000,
       "platform_id":2,"platform_slug":"psx","platform_display_name":"PS One","summary":"","path_cover_small":"","path_cover_large":"",
       "metadatum":{"genres":["RPG"],"first_release_date":852076800000},"has_multiple_files":true,"has_file_on_disk":true,
       "files":[{"id":5002,"file_name":"FF7 (Disc 1).cue","file_size_bytes":100},{"id":5003,"file_name":"FF7 (Disc 1).bin","file_size_bytes":700000000},{"id":5004,"file_name":"FF7 (Disc 2).cue","file_size_bytes":100},{"id":5005,"file_name":"FF7 (Disc 2).bin","file_size_bytes":700000000}]},
      {"id":103,"name":null,"fs_name":"Mystery.sfc","fs_name_no_ext":"Mystery","platform_id":1,"platform_slug":"snes","has_file_on_disk":true,"files":[]},
      {"id":104,"name":"Box Only","fs_name":"Box Only","fs_name_no_ext":"Box Only","platform_id":1,"platform_slug":"snes","has_file_on_disk":false,"is_physical":true}
    ],"total":4,"limit":100,"offset":0,"char_index":{},"rom_id_index":[]}
    """.trimIndent()
}
