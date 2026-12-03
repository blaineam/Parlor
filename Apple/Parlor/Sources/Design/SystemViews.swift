// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Extension point for how systems are presented. SystemBadge, SystemChip and SystemShelfHeader now live in `Design/Systems/`
/// (media-format icons, era lettering, shelf headers); a media frame for cabinet screens may be registered here.
enum SystemPresentation {
    /// Optional frame drawn around a game's cover inside the cabinet/cover card (e.g. a cartridge or disc sleeve). Return nil for the default.
    nonisolated(unsafe) static var mediaFrame: (@MainActor (Game, AnyView) -> AnyView?)?
}
