import qs.services as RenderPolicy
import Quickshell
import QtQuick
import qs.services

Text {
    id: uitext
    property bool gray: false
    // Native glyphs stay crisp at whole-pixel ratios. At fractional output or
    // shell scales (1.2x) their cache drew wrong look-alike glyphs inside the
    // scaled menu-bar popovers; distance-field glyphs are resolution independent.
    readonly property real glyphPixelRatio: Window.window?.devicePixelRatio ?? Screen.devicePixelRatio
    renderType: Math.abs(glyphPixelRatio - Math.round(glyphPixelRatio)) < 0.01 ? Text.NativeRendering : Text.QtRendering
    renderTypeQuality: Text.VeryHighRenderTypeQuality
    // Names of files, songs, networks and windows come from outside: "<b>" in one is a name, not a style.
    textFormat: Text.PlainText
    font.family: "SF Pro Display"
    color: Theme.ink(uitext, gray)
    Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(300) } }
}
