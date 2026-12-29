// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// How much room the game picture gets on a skinned screen. The skin's own screen rectangle is the starting point; skins drawn with
/// plain shapes (no background art) let the picture grow:
/// - portrait: edge to edge, from just under the top buttons down to the first control below it, so there is no gap above the pad;
/// - landscape with "overlay controls": the whole screen (inside the safe area when that is respected), controls drawn on top.
/// Skins with background art keep their authored frame (the art is a bezel around it) unless the player chooses "Over the picture".
enum SkinPictureRegion {
    static func rect(layout: SkinLayout, geometry g: SkinGeometry, container: CGSize, safe: SkinInsets,
                     controls: [SkinLayout.ResolvedControl], skinScreen: CGRect, placement: ControlsPlacement = .skinDefault) -> CGRect {
        let hasArt = layout.background.asset != nil
        let landscape = container.width > container.height
        let whole = CGRect(x: safe.left, y: safe.top, width: max(1, container.width - safe.left - safe.right), height: max(1, container.height - safe.top - safe.bottom))
        if layout.pinnedPicture == true { return skinScreen }   // a half-open foldable: nothing crosses the hinge
        switch placement {
        case .skinFrame: return skinScreen
        case .overPicture:
            if landscape { return whole }
        case .skinDefault:
            if hasArt { return skinScreen }
            if landscape { return layout.overlayControls == true ? whole : skinScreen }
        }
        // Portrait (or "Over the picture" in portrait, where controls stay below).
        // Anything that sits above the picture (menu and fast-forward buttons) keeps its strip.
        let strip = controls.filter { $0.frame.maxY <= skinScreen.minY + 1 }.map(\.frame.maxY).max()
        let top = (strip.map { $0 + 2 * g.scale }) ?? whole.minY
        // The picture stops where the first control below it starts.
        let below = controls.filter { $0.frame.minY >= skinScreen.midY }.map(\.frame.minY).min()
        var bottom = (below.map { $0 - 2 * g.scale }) ?? whole.maxY
        // A skin with a shell keeps a margin of it between the picture and the pad.
        if let limit = layout.pictureLimit { bottom = min(bottom, g.rect(SkinRect(x: 0, y: limit, w: 1, h: 1), anchor: SkinAnchor(h: .center, v: .bottom)).minY) }
        guard bottom - top > 40 else { return skinScreen }
        return CGRect(x: whole.minX, y: max(top, whole.minY), width: whole.width, height: bottom - max(top, whole.minY))
    }

    /// Whether the skin's shell shows in the part of `region` the picture leaves free. A picture is rarely the shape of the room above
    /// the pad (a 4:3 game on a tall phone leaves a strip below it); without this the strip is a dark band across the controller.
    /// Not when the picture has the whole screen (the controls float over it and there is no shell to show), and not over
    /// background art, which may have anything drawn where the picture goes.
    static func showsShell(layout: SkinLayout, region: CGRect, container: CGSize, safe: SkinInsets) -> Bool {
        guard layout.background.asset == nil else { return false }
        return region.height < container.height - safe.top - safe.bottom - 1 || region.width < container.width - safe.left - safe.right - 1
    }
}
