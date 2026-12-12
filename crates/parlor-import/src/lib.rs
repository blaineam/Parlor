// SPDX-License-Identifier: AGPL-3.0-or-later
//! Parlor's importer and library model for Windows and Linux: the Rust port of `Apple/Parlor/Sources/Library/Import`,
//! `ImportFiles.swift`, `Importer.swift` and the starter pack. The rules are the ones in `docs/IMPORT.md`; the unit tests
//! are ported from `Apple/Parlor/Tests/Logic/ImportPipelineTests.swift`. Everything streams (1 MiB chunks), reads only
//! what the user picked and never names a game anywhere but in the report returned to the caller.
pub mod chd;
pub mod crc;
pub mod cue;
pub mod detect;
pub mod flash;
pub mod gather;
pub mod hash;
pub mod identify;
pub mod import;
pub mod library;
pub mod pathx;
pub mod planner;
pub mod starter;
pub mod systems;
pub mod title;
pub mod zip;

pub use import::{import_paths, Progress, Report, Status};
pub use library::{Game, Library, Paths};
pub use systems::{system, system_for_extension, systems, System};
