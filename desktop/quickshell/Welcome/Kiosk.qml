pragma Singleton
import QtQuick
import Quickshell

// The installer's design tokens, so the welcome guide continues the screen
// people just installed with. The colours are installer/kiosk/ui/theme.slint
// verbatim (welcome-kiosk.test.cjs keeps them equal) and do not follow the
// desktop's theme: the guide is black, off-white and the brand's red, and the
// Style step previews the user's own choice instead. Red is the X and the tip
// of the step line, amber is anything that needs the person. There is no blue.
//
// Every length is written in the installer's 1280×800 design pixels and
// drawn through px(), which applies the zoom WelcomeWindow derives from the
// screen with the installer's rule (installer/kiosk/src/zoom.rs).
Singleton {
    readonly property color bg: "#000000"
    readonly property color bgDeep: "#0a0a0b"
    readonly property color card: "#0c0c0e"
    readonly property color card2: "#1a1a1d"
    readonly property color line: "#2a2a2d"
    readonly property color line2: "#55544f"
    readonly property color ink: "#f3f2ec"
    readonly property color fog: "#aeada7"
    readonly property color faint: "#8f8e88"
    readonly property color accent: "#f3f2ec"
    readonly property color accentInk: "#0a0a0b"
    readonly property color accentTint: "#24f3f2ec"
    readonly property color accentSoft: "#14f3f2ec"
    readonly property color red: "#ff2740"
    readonly property color redTint: "#14ff2740"
    readonly property color redLine: "#59ff2740"
    readonly property color amber: "#f2c14e"
    readonly property color amberTint: "#1ff2c14e"
    readonly property color scrim: "#b8000000"
    // What the installer's controls write out themselves (widgets.slint and
    // screens/system.slint): a switch that is off, a choice not taken, and
    // the same while the pointer is on it. All text here keeps 4.5:1.
    readonly property color switchOffTrack: "#4d8f8e88"
    readonly property color unchosen: "#77766f"
    readonly property color unchosenHover: "#c9c8c2"
    // The off-white a control's edge and a focused field's glow take.
    readonly property color accentLine: "#59f3f2ec"
    readonly property color accentGlow: "#29f3f2ec"

    readonly property string sans: "Space Grotesk"
    readonly property string mono: "JetBrains Mono"

    // Design pixels to logical pixels on the guide's screen.
    property real zoom: 1
    // Logical pixels of the screen left and right of the canvas, which the
    // line of steps crosses too (WelcomeWindow).
    property real margin: 0
    function px(value: real): real { return value * zoom; }
    // A hairline and the step line never fall between two pixels.
    readonly property real hair: Math.max(1, px(1))
    readonly property real rule: Math.max(2, px(3))

    // installer/kiosk/src/zoom.rs: the 1280×800 canvas fitted to the panel's
    // physical pixels, two decimals. Two differences: the guide rounds down,
    // so the canvas never overflows the screen (1440×900 gives 1.12 where the
    // installer's 1.13 crops 3 px a side), and it goes down to 0.6 instead of
    // 0.8, so a small screen still shows all of it.
    function zoomFor(width: real, height: real, ratio: real): real {
        const scale = ratio > 0 ? ratio : 1;
        if (width <= 0 || height <= 0)
            return 1;
        const fit = Math.min(width / 1280, height / 800) * scale;
        return Math.floor(Math.max(0.6, Math.min(3, fit)) * 100 + 1e-6) / 100 / scale;
    }
}
