pragma Singleton
import QtQuick
import Quickshell
import "." as Common
import "SettingsHelpers.js" as SettingsHelpers
import "ShellMetrics.js" as ShellMetrics
import "Typography.js" as Typography

// Design tokens for the glass menubar ("QuickShell Menubar" redesign).
//
// Shell surfaces can be translucent over compositor blur or opaque. The
// `dark*` / `light*` literals below are the fixed reference palettes; semantic
// surface tokens choose glass or solid, and semantic color tokens keep views
// from knowing which variant is active.
//
// The opaque colors are also the glass surfaces' contrast references. Solid
// mode draws them through semantic aliases; views never paint them directly.
Singleton {
    id: root

    // Qt does not currently expose the platform's reduced-motion preference
    // through QStyleHints. Honour an explicit service/session override instead
    // and route every shared motion token through it. Power saver asks for
    // the same thing for the battery's sake: a transition that does not run
    // is frames the bars never redraw.
    readonly property string reducedMotionValue:
        (Quickshell.env("QS_REDUCED_MOTION") || "").trim().toLowerCase()
    readonly property bool reducedMotion:
        Settings.reducedMotion || Activity.powerSaver
        || ["1", "true", "yes", "on"].includes(reducedMotionValue)
    readonly property var metrics: ShellMetrics.calculate(Settings)
    readonly property real typeScale: metrics.fontScale
    readonly property real contentScale: metrics.spacingScale
    readonly property int fontBaseSize: metrics.fontBase
    function scaled(value, scale) {
        return Math.round(value * (scale === undefined ? contentScale : scale));
    }

    function fitWidth(preferred, available, margin) {
        return ShellMetrics.fitWidth(preferred, available, margin || 0);
    }

    readonly property bool dark: Settings.effectiveMode !== "light"
    readonly property bool paletteActive:
        Settings.paletteMode === "wallpaper" && Common.Palette.ready
    // A named theme's explicit palette (Settings.themePalette) replaces the
    // fixed references below — surfaces, text and status hues — while it was
    // made for the current mode and the accent source is fixed. Every floor
    // still applies to it. Without one, nothing here changes.
    readonly property bool themePaletteActive: !paletteActive
        && Settings.paletteMode === "fixed"
        && Settings.themePalette.mode === (dark ? "dark" : "light")
    readonly property var themeColors: themePaletteActive
        ? SettingsHelpers.themeSurfaces(Settings.themePalette) : null

    // ---- reference surfaces (opaque; used for contrast math) --------------
    // The dark references are the edge-drawer redesign's warm charcoal: the
    // panel surface matches the default bar colour exactly, so an attached
    // drawer and the bar read as one continuous slab.
    //
    // Light mode mirrors that layering instead of inverting it: the large
    // surfaces (the default bar, its attached panels, dialogs) rest on a soft
    // grey near L* 93, and only small raised things — menus, a selected
    // segment — come up toward white. Near-white slabs read as glare at
    // desktop scale, and without a darker base nothing can look raised.
    readonly property color darkBackground: "#0f1219"
    readonly property color lightBackground: "#ebedf3"
    readonly property color darkPopBg: "#161a24"
    readonly property color lightPopBg: "#f4f6fa"
    readonly property color background: paletteActive
        ? (dark ? Common.Palette.background : Common.Palette.surfaceContainerHigh)
        : themePaletteActive ? themeColors.background
        : dark ? darkBackground : lightBackground
    readonly property color popBg: paletteActive ? Common.Palette.surfaceContainerLow
        : themePaletteActive ? themeColors.surface
        : dark ? darkPopBg : lightPopBg
    readonly property color darkMenuBg: "#1e2432"
    readonly property color lightMenuBg: "#fbfcfe"
    readonly property color menuBg: paletteActive
        ? (dark ? Common.Palette.surfaceContainer : Common.Palette.surface)
        : themePaletteActive ? themeColors.surfaceRaised
        : dark ? darkMenuBg : lightMenuBg
    // The least favorable opaque backdrop for copy. In dark mode that is the
    // lightest thing copy sits on: a resting card (`tile`, darkCardAlpha) on
    // the raised panel surface, or the highest container of a wallpaper
    // palette, whose cards are never lighter than it. In light mode it is the
    // base with a hovered chip on it: the darkest thing copy is drawn over.
    // Calibrating the shared copy colors here keeps one semantic ladder at
    // 4.5:1 on every panel, card, menu and group surface. A theme's surfaces
    // can be spaced far wider than these, so a themed shell takes its worst
    // one instead.
    readonly property real darkCardAlpha: SettingsHelpers.DARK_CARD_ALPHA
    readonly property color copyReferenceBg: themePaletteActive
        ? SettingsHelpers.themeReference(Settings.themePalette, chipHoverAlpha, darkCardAlpha)
        : dark
        ? (paletteActive ? Common.Palette.surfaceContainerHigh
            : SettingsHelpers.mixHex(popBg.toString(), "#ffffff", darkCardAlpha))
        : SettingsHelpers.mixHex(background.toString(),
            lightInk.toString(),
            chipHoverAlpha)
    // The bar background is always the user's explicit bar-color choice.
    // Wallpaper mode still supplies accent/status colors, but never replaces
    // this surface. This is also the exact solid-mode fill.
    readonly property color barBg: Settings.effectiveBarColor

    // Bar-attached popouts follow barBg only while the shell copy ladder stays
    // at 4.5:1 on the popout and its nested fills; contrasting or mid-tone bar
    // colours fall back to `background` so popover text never loses contrast.
    readonly property color popoutBg: SettingsHelpers.popoutBg(
        barBg.toString(), background.toString(), textFaint.toString(),
        dark, darkCardAlpha, chipHoverAlpha, lightInk.toString())

    // ---- glass ------------------------------------------------------------
    // Frosted obsidian glass in dark mode and airy studio glass in light mode,
    // calibrated for crisp readability with fast 1-pass 5K@120Hz blur. The bar
    // stays the lightest glass so wallpaper hues breathe gently through;
    // popouts and panels sit denser so copy stays sharp over busy terminals.
    readonly property color glass: Qt.rgba(barBg.r, barBg.g, barBg.b,
        dark ? 0.62 : 0.72)
    readonly property color glassPopout: Qt.rgba(popoutBg.r, popoutBg.g,
        popoutBg.b, dark ? 0.78 : 0.86)
    readonly property color glassStrong: Qt.rgba(popBg.r, popBg.g, popBg.b,
        dark ? 0.84 : 0.90)
    // Menus that float above a panel need to stay legible over it.
    readonly property color glassMenu: Qt.rgba(menuBg.r, menuBg.g, menuBg.b,
        dark ? 0.90 : 0.94)
    // A dialog is the menubar unrolled rather than a card stacked on it, so it
    // takes the shell's deepest surface and lets the hairlines and the chip
    // fills below carry every group inside it. Denser than `glass` for the
    // same reason `glassStrong` is: it holds long copy over a busy wallpaper.
    readonly property color glassPanel: Qt.rgba(background.r, background.g,
        background.b, dark ? 0.80 : 0.88)
    // Rendering uses semantic surface tokens. The raw glass colours above
    // remain the translucent variants; disabling glass swaps in opaque
    // references without making nested chip/tile fills opaque.
    readonly property bool glassActive: Settings.glassEnabled && !Settings.highContrast
    // Optional tactile GPU lighting and surface transitions (Settings →
    // Appearance → Optical effects). Automatically pauses under reduced motion,
    // power saver, high contrast or an unattended session.
    readonly property bool opticalEffects: Settings.opticalEffects
        && !reducedMotion && !Settings.highContrast && !Activity.idle
    // Solid mode matches the terminal's slight translucency (kitty's
    // background_opacity 0.95) so the bar and the terminal read as one
    // material; high contrast keeps the fully opaque fill.
    readonly property color barSurface: glassActive ? glass
        : Settings.highContrast ? barBg
        : Qt.rgba(barBg.r, barBg.g, barBg.b, 0.95)
    readonly property color popoutSurface: glassActive ? glassPopout : popoutBg
    readonly property color surfaceStrong: glassActive ? glassStrong : popBg
    readonly property color surfaceMenu: glassActive ? glassMenu : menuBg
    readonly property color panelSurface: glassActive ? glassPanel : background
    // The shell's own windows (Settings, Software, Software Update): the
    // panels' glass, but nearly solid, so a page full of copy stays readable
    // over a scrolling terminal or a bright browser.
    readonly property color appSurface: glassActive
        ? Qt.rgba(background.r, background.g, background.b, dark ? 0.90 : 0.93)
        : background
    // What is set back in such a window: Settings' list of pages.
    readonly property color appRail: dark ? Qt.rgba(5 / 255, 8 / 255, 16 / 255, 0.34)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.055)
    // Drop shadow tint for detached solid surfaces (visible only when
    // !glassActive so compositor blur never smears the shadow margin).
    readonly property color shadowColor: dark
        ? Qt.rgba(0, 0, 0, 0.50) : Qt.rgba(0, 0, 0, 0.18)
    // Full-screen scrim behind the shortcut sheet. It dims in both modes: a
    // pale wash in light mode brightened the whole screen behind a modal.
    readonly property color scrim: dark
        ? Qt.rgba(10 / 255, 8 / 255, 22 / 255, 0.42)
        : Qt.rgba(24 / 255, 22 / 255, 44 / 255, 0.28)

    // Hairlines. Light mode draws them in ink: a white line on a pale
    // surface is invisible, and every edge then melts into one white field.
    readonly property color stroke: Settings.highContrast
        ? (dark ? Qt.rgba(1, 1, 1, 0.42) : Qt.rgba(0, 0, 0, 0.44))
        : paletteActive ? Common.Palette.outlineVariant
        : dark ? Qt.rgba(0.88, 0.93, 1.0, 0.13) : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.13)
    readonly property color popBorder: stroke
    readonly property color hairline: stroke
    readonly property color hairlineSoft: paletteActive
        ? Qt.rgba(Common.Palette.outlineVariant.r, Common.Palette.outlineVariant.g,
            Common.Palette.outlineVariant.b, 0.32)
        : dark ? Qt.rgba(0.88, 0.93, 1.0, 0.06)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.06)

    // ---- menubar palette -------------------------------------------------
    // A chosen bar colour may deliberately disagree with the shell's global
    // light/dark mode. Derive its own foreground ladder so a white bar in a
    // dark shell (or the reverse) remains readable. The helper floors every
    // copy-bearing step at 4.5:1 against barBg.
    readonly property var barPalette: SettingsHelpers.barPalette(barBg.toString())
    readonly property bool barLightForeground:
        SettingsHelpers.relativeLuminance(barPalette.foreground) > 0.5
    readonly property color barTextHi: barPalette.textHi
    readonly property color barTextMid: barPalette.textMid
    readonly property color barTextLow: barPalette.textLow
    readonly property color barTextDim: barPalette.textDim
    readonly property color barTextFaint: barPalette.textFaint
    // A bar mark for something unavailable (no network, adapter off): about
    // 3:1 against the bar, never the fade that used to drop it below 2:1.
    readonly property color barTextDisabled: barPalette.textDisabled
    // Bright, cool resting ink shared by generic and product bar marks.
    readonly property color barIcon: barPalette.icon
    // The screenshot's workspace strip is the bar's clearest accent: a pale
    // blue current chip, quiet occupied labels, then tiny empty dots. Keep
    // those roles adaptive while restoring that hierarchy.
    readonly property color barWsCurrent: barAccent
    readonly property color barWsCurrentFg: barAccentFg
    readonly property color barWsCurrentGlow: barAccentGlow
    readonly property color barWsOccupied: barTextLow
    // Empty places are drawn as 1.5 px rings (2026-11), so they sit a step
    // above barDotDim: still quieter than an occupied dot, which is filled,
    // but the row of places reads at a glance.
    readonly property color barWsEmpty: barLightForeground
        ? Qt.rgba(1, 1, 1, 0.52) : Qt.rgba(0, 0, 0, 0.46)
    readonly property color barDotDim: barLightForeground
        ? Qt.rgba(1, 1, 1, 0.30) : Qt.rgba(0, 0, 0, 0.26)
    readonly property color barStroke: barLightForeground
        ? Qt.rgba(0.88, 0.93, 1.0, 0.14) : Qt.rgba(0, 0, 0, 0.12)
    readonly property color barChip: barLightForeground
        ? Qt.rgba(0.90, 0.94, 1.0, 0.065) : Qt.rgba(0.08, 0.10, 0.16, 0.055)
    readonly property color barChipHover: barLightForeground
        ? Qt.rgba(0.90, 0.95, 1.0, 0.13) : Qt.rgba(0.08, 0.10, 0.16, 0.10)

    readonly property color barAccent: SettingsHelpers.ensureContrast(
        paletteActive ? Common.Palette.primary.toString() : Settings.effectiveAccent,
        barBg.toString(), 4.5)
    readonly property var barAccentPalette: SettingsHelpers.barPalette(
        barAccent.toString())
    readonly property color barAccentFg: paletteActive
        ? SettingsHelpers.ensureContrast(Common.Palette.primaryInk.toString(),
            barAccent.toString(), 4.5) : barAccentPalette.foreground
    readonly property color barAccentGlow: Qt.rgba(
        barAccent.r, barAccent.g, barAccent.b, 0.50)
    readonly property color barRed: SettingsHelpers.ensureContrast(
        themePaletteActive ? themeColors.red : barLightForeground ? "#ff8f8f" : "#c22f2f",
        barBg.toString(), 4.5)
    readonly property var barRedPalette: SettingsHelpers.barPalette(barRed)
    readonly property color barRedFg: barRedPalette.foreground
    readonly property color barRedText: barRed
    readonly property color barAmber: SettingsHelpers.ensureContrast(
        themePaletteActive ? themeColors.amber : barLightForeground ? "#ffc26e" : "#b5761e",
        barBg.toString(), 4.5)
    readonly property color barRedBg: Qt.rgba(
        barRedText.r, barRedText.g, barRedText.b, 0.18)

    readonly property color barWxSun: SettingsHelpers.ensureContrast(
        "#ffc26e", barBg.toString(), 4.5)
    readonly property color barWxMoon: SettingsHelpers.ensureContrast(
        "#bfc6da", barBg.toString(), 4.5)
    readonly property color barWxCloud: SettingsHelpers.ensureContrast(
        barLightForeground ? "#a8b0c4" : "#5c6377",
        barBg.toString(), 4.5)
    readonly property color barWxFog: SettingsHelpers.ensureContrast(
        barLightForeground ? "#949aa8" : "#5f6572",
        barBg.toString(), 4.5)
    readonly property color barWxRain: SettingsHelpers.ensureContrast(
        "#6ab0ea", barBg.toString(), 4.5)
    readonly property color barWxSnow: SettingsHelpers.ensureContrast(
        barLightForeground ? "#c8e2f5" : "#4a8fbe",
        barBg.toString(), 4.5)
    readonly property color barWxStorm: SettingsHelpers.ensureContrast(
        "#a992e0", barBg.toString(), 4.5)

    // ---- fills ------------------------------------------------------------
    // chip: a resting pill inside the bar. chipHover: the same pill lit, and
    // the open/held state. tile: a recessed block inside a panel.
    //
    // Light mode draws all three as ink over whatever surface is below —
    // Material's state-layer approach — in both palette modes. Tonal
    // container fills could not recess: on the light base the highest
    // container is the base itself, so hover and tiles disappeared.
    readonly property color lightInk: paletteActive ? Common.Palette.surfaceInk : themePaletteActive ? themeColors.ink : "#141926"
    readonly property real chipAlpha: 0.07
    readonly property real chipHoverAlpha: 0.13
    readonly property real tileAlpha: 0.06
    readonly property color chip: dark
        ? (paletteActive
            ? Qt.rgba(Common.Palette.surfaceContainer.r, Common.Palette.surfaceContainer.g,
                Common.Palette.surfaceContainer.b, 0.56)
            : Qt.rgba(0.92, 0.96, 1.0, 0.08))
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, chipAlpha)
    readonly property color chipHover: dark
        ? (paletteActive
            ? Qt.rgba(Common.Palette.surfaceContainerHigh.r, Common.Palette.surfaceContainerHigh.g,
                Common.Palette.surfaceContainerHigh.b, 0.74)
            : Qt.rgba(0.92, 0.96, 1.0, 0.16))
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, chipHoverAlpha)
    readonly property color tile: dark
        ? (paletteActive
            ? Qt.rgba(Common.Palette.surfaceContainerHigh.r, Common.Palette.surfaceContainerHigh.g,
                Common.Palette.surfaceContainerHigh.b, 0.62)
            : Qt.rgba(1, 1, 1, darkCardAlpha))
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, tileAlpha)
    // The chosen option of a settings segmented control, raised out of its
    // chip-filled track: lighter than the track in dark mode, near white in
    // light mode, so the selection reads without borrowing the accent.
    readonly property color segmentSelected: dark
        ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.94)
    // Occupied workspace pips are functional state, not decorative furniture:
    // keep them well above dotDim while the focused pip remains uniquely accent.
    readonly property color wsOccupied: dark
        ? Qt.rgba(1, 1, 1, 0.72) : Qt.rgba(28 / 255, 26 / 255, 46 / 255, 0.62)

    // Aliases, so every popover keeps reading one vocabulary. There are no
    // cards left in the shell's dialogs, so the names that used to mean "a
    // container with a fill and a border" now mean the resting chip the
    // menubar draws: the same recessed step, without the container.
    readonly property color hoverFill: chip
    readonly property color hoverFillStrong: chipHover
    readonly property color activeFill: chip
    readonly property color cardFill: chip
    readonly property color insetSurface: chip

    // ---- state system (2026-11, docs/shell-states.md) ---------------------
    // Hover is the neutral chip above; the current item is an accent tint, so
    // "where I am" never looks like "where the pointer is". Marks laid on a
    // state — the 3 px rail edge, a selected tile's border, the focus ring —
    // clear 3:1 over copyReferenceBg in every palette
    // (SettingsHelpers.stateTokens, state-tokens.test.cjs).
    readonly property var stateTokens: SettingsHelpers.stateTokens(
        accent.toString(), copyReferenceBg.toString(), dark)
    readonly property color selectedFill: paletteActive
        ? Qt.rgba(Common.Palette.primaryContainer.r, Common.Palette.primaryContainer.g,
            Common.Palette.primaryContainer.b, dark ? 0.58 : 0.66)
        : Qt.rgba(accent.r, accent.g, accent.b, stateTokens.selectedAlpha)
    readonly property color selectedMark: stateTokens.selectedMark
    readonly property int selectedEdgeWidth: 3
    readonly property int selectedBorderWidth: 2
    // The keyboard focus ring: drawn as a Rectangle border, which Qt Quick
    // paints inside the item, so clipping parents cannot cut it off and it
    // lands on whole pixels at fractional scales. Shown only for keyboard
    // modality (FocusModality); a pointer press hides it.
    readonly property color focusRing: stateTokens.focusRing
    readonly property int focusRingWidth: 2
    readonly property bool focusVisible: Common.FocusModality.keyboard
    function focusWidth(focused) {
        return focused && Common.FocusModality.keyboard ? focusRingWidth : 0;
    }
    // A switch that is off: a quiet track, a boundary and knob in textMid.
    readonly property color switchOffTrack: Qt.rgba(textFaint.r, textFaint.g,
        textFaint.b, stateTokens.switchOffTrackAlpha)
    readonly property color switchOffBorder: textMid
    readonly property color switchOffKnob: textMid
    readonly property color switchOnKnob: SettingsHelpers.contrastRatio("#ffffff", accent.toString()) >= 1.9 ? "#ffffff" : accentFg

    // ---- text -------------------------------------------------------------
    // The design's --txt3 lands at 3.2:1 over the panel reference, below the
    // 4.5:1 floor this shell holds itself to. The low steps are lifted to the
    // lightest value that clears AA on a card (copyReferenceBg), not just on
    // the bare panel: the 2026-11 review found card copy at 3.4:1. They keep
    // their spacing (7, 5.7, 5 and 4.6:1 there) and are verified by
    // tests/quickshell/typography.test.cjs; `dotDim` is the one decorative
    // token and must never carry copy.
    readonly property color darkTextHi: "#f4f7fc"
    readonly property color darkTextMid: "#c2cad8"
    readonly property color darkTextLow: "#adb6c7"
    readonly property color darkTextDim: "#a1abc0"
    readonly property color darkTextFaint: "#98a3b8"
    readonly property color darkIcon: "#cfd6e4"
    // Disabled content, about 3:1 on the same reference (textDisabled).
    readonly property color darkTextDisabled: "#788194"

    // The light ladder is held against `lightBackground` under a hovered
    // chip, the darkest surface copy sits on, rather than a lighter panel.
    readonly property color lightTextHi: "#141926"
    readonly property color lightTextMid: "#394156"
    readonly property color lightTextLow: "#464e64"
    readonly property color lightTextDim: "#4b536a"
    readonly property color lightTextFaint: "#505870"
    readonly property color lightIcon: "#2e3548"
    readonly property color lightTextDisabled: "#6e7588"

    // A theme's own ladder keeps its colours wherever they read and lifts
    // the rest to the same floors (SettingsHelpers.themeTextPalette).
    readonly property var textPalette: paletteActive
        ? SettingsHelpers.semanticPalette(copyReferenceBg.toString(),
            Common.Palette.surfaceInk.toString(), Common.Palette.surfaceVariantInk.toString())
        : themePaletteActive
        ? SettingsHelpers.themeTextPalette(copyReferenceBg.toString(), Settings.themePalette)
        : null
    readonly property color textHi: textPalette ? textPalette.textHi
        : dark ? darkTextHi : lightTextHi
    readonly property color textMid: textPalette ? textPalette.textMid
        : dark ? darkTextMid : lightTextMid
    readonly property color textLow: textPalette ? textPalette.textLow
        : dark ? darkTextLow : lightTextLow
    readonly property color textDim: textPalette ? textPalette.textDim
        : dark ? darkTextDim : lightTextDim
    readonly property color textFaint: textPalette ? textPalette.textFaint
        : dark ? darkTextFaint : lightTextFaint
    readonly property color icon: textPalette ? textPalette.icon
        : dark ? darkIcon : lightIcon
    // Disabled content (docs/shell-states.md): a disabled control's label,
    // glyph, boundary and knob. Dimmed so it reads as unavailable, but about
    // 3:1 over copyReferenceBg so it stays readable. One token rather than an
    // opacity fade, whose result depends on whatever it fades. The reason a
    // control is disabled is copy, and keeps its own step of the ladder.
    readonly property color textDisabled: textPalette ? textPalette.textDisabled
        : dark ? darkTextDisabled : lightTextDisabled
    // Decorative only — empty workspace pips and inactive rails.
    readonly property color dotDim: dark
        ? Qt.rgba(245 / 255, 244 / 255, 251 / 255, 0.30)
        : Qt.rgba(28 / 255, 26 / 255, 46 / 255, 0.26)
    // Copy drawn on top of the accent or on a photographic tile.
    readonly property color textOnAccent: accentFg

    // ---- accent and status -------------------------------------------------
    readonly property color accent: paletteActive ? Common.Palette.primary
        : Settings.effectiveAccent
    // Pale chosen accents are valid fills, but cannot also be readable ink
    // on light panels. Keep the user's color and resolve copy independently.
    readonly property color accentText: SettingsHelpers.ensureContrast(
        accent.toString(), copyReferenceBg.toString(), 4.5)
    // Derived rather than fixed white: the blue brand accent needs
    // dark ink on it, and any pale fixed accent has the same problem. A
    // theme's own background is that ink wherever it reads on the accent:
    // the Prompt theme's charcoal on its pale grey, as the prompt draws it.
    readonly property color accentFg: paletteActive
        ? SettingsHelpers.ensureContrast(Common.Palette.primaryInk.toString(),
            accent.toString(), 4.5)
        : SettingsHelpers.foregroundFor(accent.toString()) === "#ffffff" ? "#ffffff"
        : themePaletteActive && SettingsHelpers.contrastRatio(themeColors.background,
            accent.toString()) >= 4.5 ? themeColors.background
        : "#1c1c12"
    // Full accent belongs on small state marks. Large selected controls use a
    // calmer opaque container mixed into the panel reference, so a vivid fixed
    // choice or wallpaper palette cannot turn broad UI areas fluorescent.
    readonly property color accentContainer: SettingsHelpers.mixHex(
        popBg.toString(), accent.toString(), dark ? 0.46 : 0.30)
    readonly property color accentContainerFg: SettingsHelpers.foregroundFor(
        accentContainer.toString())
    readonly property color accentSoft: paletteActive
        ? Qt.rgba(Common.Palette.primaryContainer.r, Common.Palette.primaryContainer.g,
            Common.Palette.primaryContainer.b, 0.72)
        : Qt.rgba(accent.r, accent.g, accent.b, 0.24)
    readonly property color accentGlow: Qt.rgba(accent.r, accent.g, accent.b, 0.50)
    readonly property color accentBg: accentSoft
    readonly property color accentBgSoft: paletteActive
        ? Qt.rgba(Common.Palette.primaryContainer.r, Common.Palette.primaryContainer.g,
            Common.Palette.primaryContainer.b, 0.42)
        : Qt.rgba(accent.r, accent.g, accent.b, 0.12)
    readonly property color accentHover: Qt.lighter(accent, 1.25)

    // A theme supplies its own status hues; its fills tint with them.
    readonly property color red: paletteActive ? Common.Palette.errorRole
        : themePaletteActive ? themeColors.red : "#ff6b6b"
    readonly property color redText: paletteActive
        ? SettingsHelpers.ensureContrast(Common.Palette.errorRole.toString(),
            copyReferenceBg.toString(), 4.5)
        : themePaletteActive
        ? SettingsHelpers.ensureContrast(themeColors.red, copyReferenceBg.toString(), 4.5)
        : dark ? "#ff8f8f" : "#c22f2f"
    readonly property color redBg: paletteActive
        ? Qt.rgba(Common.Palette.errorContainer.r, Common.Palette.errorContainer.g,
            Common.Palette.errorContainer.b, 0.68)
        : themePaletteActive ? Qt.rgba(red.r, red.g, red.b, 0.18)
        : Qt.rgba(1, 107 / 255, 107 / 255, 0.18)
    readonly property color redBgSoft: paletteActive
        ? Qt.rgba(Common.Palette.errorContainer.r, Common.Palette.errorContainer.g,
            Common.Palette.errorContainer.b, 0.42)
        : themePaletteActive ? Qt.rgba(red.r, red.g, red.b, 0.10)
        : Qt.rgba(1, 107 / 255, 107 / 255, 0.10)
    readonly property color redBorder: paletteActive ? Common.Palette.outlineVariant
        : themePaletteActive ? Qt.rgba(red.r, red.g, red.b, 0.38)
        : Qt.rgba(1, 107 / 255, 107 / 255, 0.38)

    // The hues the amber and green fills tint with; also what their copy
    // starts from before the contrast floor.
    readonly property color amberSeed: themePaletteActive ? themeColors.amber
        : dark ? "#ffc26e" : "#b5761e"
    readonly property color amber: SettingsHelpers.ensureContrast(
        amberSeed.toString(), copyReferenceBg.toString(), 4.5)
    readonly property color amberBg: Qt.rgba(amberSeed.r, amberSeed.g, amberSeed.b,
        dark ? 0.17 : 0.14)
    readonly property color amberBgSoft: Qt.rgba(amberSeed.r, amberSeed.g, amberSeed.b,
        dark ? 0.09 : 0.08)
    readonly property color amberBorder: Qt.rgba(amberSeed.r, amberSeed.g, amberSeed.b,
        dark ? 0.38 : 0.35)

    readonly property color okSeed: themePaletteActive ? themeColors.green
        : dark ? "#63d68c" : "#1f9d57"
    readonly property color ok: SettingsHelpers.ensureContrast(
        okSeed.toString(), copyReferenceBg.toString(), 4.5)
    readonly property color connected: ok
    readonly property color okBg: Qt.rgba(okSeed.r, okSeed.g, okSeed.b, dark ? 0.16 : 0.14)
    readonly property color okBgSoft: Qt.rgba(okSeed.r, okSeed.g, okSeed.b, dark ? 0.10 : 0.08)

    // The recessed console surface sits below the surrounding tiles.
    readonly property color well: dark
        ? Qt.rgba(16 / 255, 14 / 255, 28 / 255, 0.55)
        : Qt.rgba(24 / 255, 22 / 255, 44 / 255, 0.05)

    // Accent at an arbitrary alpha, for the few fills outside the standard
    // tints. Tracks the settings accent like accentSoft does.
    function accentAlpha(alpha) {
        return Qt.rgba(accent.r, accent.g, accent.b, alpha);
    }

    readonly property real stateHoverOpacity: 0.08
    readonly property real statePressedOpacity: 0.12

    // Weather icon tints — the one place the bar carries real colour, so
    // they stay a shade below full saturation to sit inside the palette.
    readonly property color wxSun: SettingsHelpers.ensureContrast(
        "#ffc26e", copyReferenceBg.toString(), 4.5)
    readonly property color wxMoon: SettingsHelpers.ensureContrast(
        "#bfc6da", copyReferenceBg.toString(), 4.5)
    readonly property color wxCloud: SettingsHelpers.ensureContrast(
        dark ? "#a8b0c4" : "#5c6377", copyReferenceBg.toString(), 4.5)
    readonly property color wxFog: SettingsHelpers.ensureContrast(
        dark ? "#949aa8" : "#5f6572", copyReferenceBg.toString(), 4.5)
    readonly property color wxRain: SettingsHelpers.ensureContrast(
        "#6ab0ea", copyReferenceBg.toString(), 4.5)
    readonly property color wxSnow: SettingsHelpers.ensureContrast(
        dark ? "#c8e2f5" : "#4a8fbe", copyReferenceBg.toString(), 4.5)
    readonly property color wxStorm: SettingsHelpers.ensureContrast(
        "#a992e0", copyReferenceBg.toString(), 4.5)

    // ---- typography --------------------------------------------------------
    // One pairing for the whole shell, the installer's and the welcome guide's
    // (docs/shell-typography.md): a sans for headings, body copy and buttons,
    // and a monospace for labels, keycaps, versions and data. `fontMenu` is
    // the sans. It is settings-driven — the family strings live in
    // SettingsHelpers.FONT_CHOICES so the picker and this token agree — and
    // every surface draws its copy through it: the bar, the panels hanging off
    // it, the launcher, the toasts and the overlays. Space Grotesk is the
    // default since the 2026-11 review; JetBrains Mono stays a choice for
    // anyone who wants the all-monospace shell. `fontSans` is the shipped
    // default that `fontMenu` falls back to, and nothing draws it directly; a
    // view that named it would be opting out of the setting.
    readonly property string fontSans: "Inter"
    readonly property string fontMenu: {
        const choice = Settings.fontChoices.find(f => f.id === Settings.font);
        return choice ? choice.family : fontSans;
    }
    readonly property string fontMono: "JetBrainsMono Nerd Font"
    // Nerd Font icons as glyphs: the Control Center button's chosen icon and
    // the operating system's logo (Common/ControlIconHelpers.js). Every
    // installation has this face, and the terminal prompt draws the same one.
    readonly property string fontNerdIcons: "JetBrainsMono Nerd Font"
    // Numeric readings — the clock, percentages, meters, resets — versions,
    // tables of values and code. A reading set in a monospace is recognisably
    // an instrument value rather than prose. Space Grotesk pairs with
    // JetBrains Mono as it does in the installer; the edge-drawer redesign set
    // Geist Mono against Figtree, and the other sans choices keep that.
    readonly property string fontNumeric: Settings.font === "mono" || Settings.font === "grotesk"
        ? fontMono : "Geist Mono"
    // Uppercase section labels and kickers ("TOP PROCESSES", a settings
    // group's heading): the installer's mono kickers, in the same face as the
    // data they introduce.
    readonly property string fontLabel: fontNumeric

    // One library owns the scale AND its usage by native and plugin surfaces.
    readonly property var typography: Typography.resolve(fontBaseSize)
    // Compatibility aliases; new views select a named typography usage role.
    readonly property int fontMicro: typography.metadata
    readonly property int fontTiny: typography.secondary
    readonly property int fontCaption: typography.caption
    readonly property int fontBody: typography.primary
    readonly property int fontHeading: typography.heading
    readonly property int fontProminent: typography.title
    readonly property int fontDisplay: typography.display
    readonly property int fontHero: typography.displayLarge
    // The day of the month where a date is all a tile has to say.
    readonly property int fontDayNumber: Typography.pixels(fontBaseSize, 3.3)
    // The track on the Music panel's cover, read from across the desk.
    readonly property int fontTrack: Typography.pixels(fontBaseSize, 1.5)
    // The one number a dialog is about: what the speed test measured.
    readonly property int fontReading: Typography.pixels(fontBaseSize, 2.57)
    // Monospaced faces set wider than they are tall, so a measure that reads
    // comfortably at 1.45 in the proportional faces runs together in JetBrains
    // Mono. Space Grotesk's large x-height and tight default leading want a
    // half step more than the others. The step is per-face rather than
    // global: raising it for everyone would loosen prose that is already
    // correct.
    readonly property real proseLineHeight: Settings.font === "mono" ? 1.55
        : Settings.font === "grotesk" ? 1.5 : 1.45

    // Standard font weights match Omarchy's regular copy and bold headings.
    readonly property int weightRegular: 400
    readonly property int weightMedium: 500
    readonly property int weightSemibold: 600
    readonly property int weightBold: 700

    readonly property int iconTiny: scaled(11, typeScale)
    readonly property int iconSmall: scaled(13, typeScale)
    readonly property int iconMedium: scaled(16, typeScale)
    // Emoji are pictures: one among others, one to choose, and the chosen one.
    readonly property int emojiSmall: scaled(18)
    readonly property int emojiMedium: scaled(24)
    readonly property int emojiLarge: scaled(32)
    readonly property int iconLarge: scaled(20, typeScale)
    readonly property int iconHero: scaled(27, typeScale)

    // Bar labels share the body baseline used by controls and plugins.
    readonly property int barTextSize: typography.bar
    readonly property int barLabelSize: typography.bar
    readonly property int barIconSize: scaled(15, typeScale)
    readonly property var tabularNumberFeatures: ({ "tnum": 1 })

    // ---- metrics -----------------------------------------------------------
    // Bar geometry is settings-driven. Hug and attached styles meet the
    // screen edge; floating restores the screenshot's slightly wider side
    // inset while continuing to use the configurable gap and radius.
    readonly property int barHeight: Math.max(Settings.barHeight, chipHeight + 8)
    readonly property bool barFloating: Settings.barStyle === "floating"
    readonly property bool barHug: Settings.barStyle === "hug"
    readonly property int barTopMargin: barFloating ? Settings.gap : 0
    readonly property int barSideMargin: barFloating ? Settings.gap + 4 : 0
    readonly property int clusterRadius: barFloating ? Settings.barRadius : 0
    // One corner system for compositor windows and every non-pill shell
    // surface. Semantic aliases below keep call sites descriptive while the
    // geometry stays aligned with the Hug corners.
    readonly property int surfaceRadius: 16
    readonly property int hugCornerSize: surfaceRadius
    // Its own windows are as round as its panels (owner's choice, 2026-12-28).
    // Hyprland cuts them: the same number is in desktop/hypr/looknfeel.lua.
    readonly property int appWindowRadius: 24
    // Inner gutter either side of the bar's content, and the gap between the
    // three sections.
    readonly property int barPadding: 8
    readonly property int barSpacing: 5

    // Sleek macOS-proportioned controls inside a 34 px glass menubar while the
    // outer slab remains independently height-adjustable.
    readonly property int chipHeight: scaled(26)
    readonly property int chipInnerHeight: scaled(22)
    readonly property int chipRadius: 8
    readonly property int pillRadius: 999
    readonly property int roundButton: scaled(26)
    readonly property int tooltipHeight: scaled(28)

    readonly property int popWidth: scaled(408, contentScale)
    // The Control Center and Today: each holds one width whatever is open in
    // it, so nothing on it slides aside.
    readonly property int drawerWidth: scaled(Settings.drawerWidth, contentScale)
    readonly property int todayWidth: scaled(634, contentScale)
    readonly property int surfacePadding: scaled(16)
    readonly property int controlHeight: scaled(46)
    // Inline action pills sit beside copy inside compact cards. They need a
    // smaller target than standalone header, footer and form controls so a
    // two-line tile does not grow or clip when its actions are revealed.
    readonly property int inlineActionHeight: scaled(32)
    readonly property int settingsControlHeight: Math.max(scaled(28), fontBody + scaled(12))
    // A panel takes the shared surface corner and everything inside it takes the bar's
    // chip corner. `surfaceRadius` stays where it is: it is the compositor's
    // window rounding (desktop/hypr/looknfeel.lua) and the Hug corners
    // that have to match it, not a shell-internal design choice.
    readonly property int popRadius: panelRadius
    // Concentric corners (2026-11-24 review): something inset by `inset`
    // inside a surface whose corner is `outer` takes `outer - inset`, so the
    // two curves share a centre, but never less than `minimum` (4 by
    // default): a nearly square corner inside a round one reads as a
    // mistake. Use it for focus/selection rings around a control and for
    // tiles inside a padded card.
    function concentricRadius(outer, inset, minimum) {
        return Math.max(minimum === undefined ? 4 : minimum, Math.round(outer - inset));
    }
    readonly property int cardRadius: chipRadius
    readonly property int rowRadius: chipRadius
    // Corners rounder than the concentric rule gives (John, 2026-11-27), from
    // Ask Cybex's first mockup: the password box's blocks, small chips on a
    // line, and a bubble's corner towards the person. They follow Panel
    // corners, so square panels square them too.
    readonly property int assistantBlockRadius: Math.round(panelRadius * 0.75)
    readonly property int assistantRowRadius: Math.round(panelRadius * 0.5)
    readonly property int assistantPointRadius: Math.round(panelRadius * 0.25)
    // The Control Center's own family (owner's choice, 2026-12-28): rounder
    // than the panels beside it, and one tile shape for everything on it.
    readonly property int controlPanelRadius: Math.round(panelRadius * 1.5)
    readonly property int controlTileRadius: Math.round(panelRadius * 1.125)
    // A message over the desktop: a panel of one card.
    readonly property int controlCardRadius: Math.round(panelRadius * 1.25)
    readonly property int controlMarkRadius: Math.round(panelRadius * 0.8)
    readonly property int controlRowRadius: Math.round(panelRadius * 0.7)
    readonly property int controlGap: scaled(7)
    // Its tiles: the resting chip in the dark, and white cards in daylight,
    // where a tint of ink over a pale surface only looks grey.
    readonly property color controlTile: dark ? chip : Qt.rgba(1, 1, 1, 0.66)
    readonly property color controlTileHover: dark ? chipHover : Qt.rgba(1, 1, 1, 0.96)
    // What is cut into the Control Center rather than laid on it: the faders'
    // empty part and the trays.
    readonly property color controlWell: dark ? Qt.rgba(3 / 255, 6 / 255, 14 / 255, 0.38)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.075)
    // The launcher's chosen row or tile is raised (controlTileHover): by day it
    // has a card's edge, and with high contrast a line that says it.
    readonly property int launcherChosenEdge: Settings.highContrast ? 2 : dark ? 0 : cardEdgeWidth
    readonly property color launcherChosenInk: Settings.highContrast ? focusRing : cardEdge

    // Gap between the bar's inner edge and the top of a panel hanging from it.
    readonly property int popGap: 6

    // ---- dialog metrics ----------------------------------------------------
    // A dialog answers to the bar rather than to the card system above: it
    // takes the bar's own corner, so squaring the menubar squares the panels
    // hanging off it, and its rows keep the bar's compact rhythm. The list row
    // is the menubar's own default height, held as a literal so a taller bar
    // does not drag every thread row up with it.
    readonly property color surfaceBorderBase: Settings.surfaceBorderMode === "custom"
        ? Settings.surfaceBorderColor : Settings.surfaceBorderMode === "subtle" ? stroke : accent
    // Light mode's edges (2026-11 review). A pale popover, launcher, toast or
    // bar tooltip over a pale window dissolves into it, and a compositor
    // shadow is not guaranteed, so with no border chosen light mode draws a
    // 1 px ink edge around every floating surface. Dark mode keeps its
    // borderless look, and a border the user chose replaces the edge.
    readonly property color surfaceEdge: Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.18)
    readonly property bool surfaceEdgeShown: !dark && !Settings.highContrast
        && Settings.surfaceBorderWidth === 0
    readonly property color surfaceBorderColor: surfaceEdgeShown ? surfaceEdge
        : Qt.rgba(surfaceBorderBase.r, surfaceBorderBase.g, surfaceBorderBase.b,
            surfaceBorderBase.a * (Settings.highContrast ? 1 : Settings.surfaceBorderOpacity / 100))
    readonly property int surfaceBorderWidth: Settings.highContrast
        ? Math.max(2, Settings.surfaceBorderWidth)
        : surfaceEdgeShown ? 1 : Settings.surfaceBorderWidth
    // The same edge for a card inside a window (an app tile, a summary card):
    // in light mode its chip fill alone is a 1.1:1 step that washes out, and
    // in dark glass mode a crisp frosted specular rim lifts layered cards like
    // macOS Liquid Glass. Solid dark mode stays borderless.
    readonly property int cardEdgeWidth: dark ? (glassActive ? 1 : 0) : 1
    readonly property color cardEdge: dark
        ? (glassActive ? Qt.rgba(0.86, 0.94, 1.0, 0.14) : "transparent")
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.14)
    readonly property color cardSheenTop: dark
        ? Qt.rgba(0.92, 0.97, 1.0, glassActive ? 0.08 : 0.0)
        : Qt.rgba(1, 1, 1, glassActive ? 0.55 : 0.0)
    readonly property color cardSheenEdge: dark
        ? Qt.rgba(0.92, 0.97, 1.0, glassActive ? 0.18 : 0.0)
        : Qt.rgba(1, 1, 1, glassActive ? 0.75 : 0.0)
    readonly property color orbRimInactive: dark
        ? Qt.rgba(0.88, 0.94, 1.0, glassActive ? 0.16 : 0.0)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.14)
    readonly property int panelRadius: Settings.surfaceCornerRadius
    readonly property int panelPadding: scaled(14)
    readonly property int sectionHeaderHeight: scaled(22)
    readonly property int panelRowHeight: settingsControlHeight
    readonly property int listRowHeight: scaled(34)
    // A panel's title block: subject on one line, its qualifiers on the next,
    // closed by a hairline. The footer carries one line and no more.
    readonly property int panelHeaderHeight: scaled(52)
    readonly property int panelFooterHeight: scaled(30)
    // Between two rows in one group, and between two groups.
    readonly property int panelRowSpacing: scaled(2)
    readonly property int panelSectionSpacing: scaled(16)

    // The settings workspace uses one stable label lane in every font. Rows
    // stack below their labels only when the page itself becomes narrow.
    // Settings distinguish compact rows, related content, subsections and
    // groups. A subsection owns its leading space, including inside revealers.
    // A settings page is read top to bottom rather than glanced at like a
    // popover, so it spaces its groups wider than the panels do: the gap alone
    // separates them, and a heading sits visibly closer to its own rows than
    // to the group above.
    readonly property int settingsRowSpacing: scaled(4)
    readonly property int settingsContentSpacing: scaled(8)
    readonly property int settingsSubsectionSpacing: scaled(20)
    readonly property int settingsGroupSpacing: scaled(28)
    readonly property int controlSpacing: scaled(8)
    readonly property int iconTextSpacing: scaled(6)
    readonly property int settingsStackOffset: typography.control + settingsContentSpacing

    readonly property int settingsLabelWidth: scaled(132, typeScale)
    // The modified-mark gutter in front of every settings row: a 6px dot and
    // its gap, reserved so a row changing state never shifts its label.
    readonly property int settingsMarkInset: scaled(18)
    readonly property int settingsNarrowWidth: scaled(520, typeScale)

    // Switch geometry per surface, for Common/Toggle.qml: `box` is the space
    // the switch takes in its layout, `track` the pill drawn centred inside
    // it. The knob always sits 4px inside the track height, so it follows
    // from `track` alone. Every track is at least 24 px tall (the 2026-11
    // review measured 32 × 18) at the old 1.7:1 proportions, and the pointer
    // target reaches at least switchHitMin in both directions even where the
    // box is shorter (Toggle extends it invisibly).
    readonly property int switchHitMin: 32
    readonly property var switchPopover: ({
        box: Qt.size(48, 34),
        track: Qt.size(42, 24)
    })
    readonly property var switchRow: ({
        box: Qt.size(48, root.settingsControlHeight),
        track: Qt.size(42, 24)
    })
    readonly property var switchCompact: ({
        box: Qt.size(46, root.settingsControlHeight),
        track: Qt.size(40, 24)
    })

    // ---- motion ------------------------------------------------------------
    // One rhythm: every movement in the shell lasts one of six lengths, each
    // half as long again as the one before. What moves together ends
    // together, and nothing has a pace of its own. Windows and workspaces
    // keep to the same six (desktop/hypr/looknfeel.lua).
    //
    //   quick    a tint, a mark letting go, a page making way
    //   brief    a press, something fading in, a surface leaving
    //   steady   something opening, growing or sliding a short way
    //   calm     something crossing a good part of the screen
    //   slow     a light that is only there to be noticed
    //   grand    the whole desktop changing
    //
    // What repeats while it works has two of its own: a turn (a spinner, one
    // breath in or out) and a sweep (a bar with no known end). A drift that
    // never ends says how many seconds() it takes: that is its speed.
    //
    // A movement takes the name below that says what it does, or one of these;
    // never a number (tests/quickshell/motion-lengths.test.cjs).
    readonly property int quick: 90
    readonly property int brief: 140
    readonly property int steady: 210
    readonly property int calm: 320
    readonly property int slow: 480
    readonly property int grand: 720
    readonly property int turn: 900
    readonly property int sweep: 1400

    function seconds(count) {
        return Math.round(count * 1000);
    }

    // Continuous movement inside the shell uses one spring-like curve with a
    // small overshoot. A panel entering or leaving is directional instead: it
    // decelerates away from its trigger and accelerates back into it. Colour
    // and opacity never overshoot: an overshooting fade reads as a flicker.
    //
    // Reduced motion (2026-11-24 review) removes movement, scaling and
    // overshoot, but keeps short cross-fades on the opacity tokens below
    // (the *Fade*/*Close* ones), so surfaces still appear and leave gently
    // instead of cutting in. Tokens that also move things stay at 0.
    readonly property var springCurve: [0.32, 1.15, 0.3, 1.0, 1.0, 1.0]
    readonly property var easeOutCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
    readonly property var easeInCurve: [0.4, 0.0, 1.0, 1.0, 1.0, 1.0]

    // Behind the picture that covers a change between dark and light colours
    // change at once: that picture is the fade. ScreenCover.qml sets it.
    property bool covered: false
    // Hover tint and other pure colour cross-fades.
    readonly property int chipFadeDuration: reducedMotion || covered ? 0 : quick
    // A control acknowledging a press (scale down and back).
    readonly property int pressDuration: reducedMotion ? 0 : brief
    // Something growing or sliding inside the bar: a revealed tray, a
    // widening workspace pip, the media transport unfolding.
    readonly property int expandDuration: reducedMotion ? 0 : steady
    // Surface-level colour changes — theme switch, accent change.
    readonly property int surfaceDuration: reducedMotion || covered ? 0 : steady
    // A panel entering: the transform moves while opacity eases, so the
    // shape arrives a beat after the content becomes legible.
    readonly property int panelMotionDuration: reducedMotion ? 0 : steady
    readonly property int overviewDuration: reducedMotion ? 0 : calm
    readonly property int overviewFadeDuration: reducedMotion ? quick : brief
    // The menubar arriving at the first start of a session (Bar.qml), once
    // the desktop's wallpaper is on screen: it fades in while settling the
    // last few pixels from its screen edge. Reduced motion keeps a short
    // fade alone.
    readonly property int barEntranceDuration: reducedMotion ? brief : calm
    readonly property int barEntranceTravel: reducedMotion ? 0 : 6
    // Opacity only: kept short under reduced motion.
    readonly property int panelFadeDuration: reducedMotion ? quick : brief
    readonly property int panelCloseDuration: reducedMotion ? quick : brief
    // Cross-fade when one panel morphs into another in the same surface.
    readonly property int popoutContentFadeDuration: reducedMotion ? 0 : brief
    readonly property int popoutContentRevealDelay: reducedMotion ? 0 : 30
    // One page replacing another inside a panel or window (PageEnter,
    // PageLeave): the old one is gone in a moment, the new one settles from
    // the side the person is heading for.
    readonly property int pageEnterDuration: reducedMotion ? 0 : steady
    readonly property int pageEnterTravel: reducedMotion ? 0 : scaled(18)
    readonly property int pageLeaveDuration: reducedMotion ? 0 : quick
    readonly property int pageLeaveTravel: reducedMotion ? 0 : scaled(14)
    // One icon blending into the next (Sym.blend, PlayGlyph), and a row
    // leaving a list or the dock before the others close up.
    readonly property int blendDuration: reducedMotion ? 0 : steady
    readonly property int leaveDuration: reducedMotion ? 0 : brief
    readonly property int leaveTravel: reducedMotion ? 0 : scaled(44)
    readonly property int closeUpDuration: reducedMotion ? 0 : steady

    // The welcome guide's step line travelling to the next step, as long as
    // the installer's (installer/kiosk/ui/app.slint, Line).
    readonly property int guideLineDuration: reducedMotion ? 0 : grand

    // Bar popouts answer more quickly than modal surfaces. Opening and closing
    // and switching between triggers settle without overshooting.
    readonly property int popoutOpenDuration: reducedMotion ? 0 : steady
    readonly property int popoutCloseDuration: reducedMotion ? 0 : brief
    readonly property int popoutMorphDuration: reducedMotion ? 0 : steady
    readonly property int popoutFadeInDuration: brief
    readonly property int popoutFadeOutDuration: reducedMotion ? quick : brief
    readonly property real popoutInitialScale: reducedMotion ? 1 : 0.975
    readonly property int popoutTravel: reducedMotion ? 0 : 10
    readonly property var popoutEnterCurve: [0.05, 0.7, 0.1, 1.0, 1.0, 1.0]
    readonly property var popoutExitCurve: easeInCurve
    readonly property var popoutMorphCurve: easeOutCurve

    // The launcher is keyboard-critical and its warm content is usable while
    // the card enters. Keep its visual acknowledgment brisk and free of the
    // slower modal spring or per-result stagger.
    readonly property int launcherOpenDuration: reducedMotion ? 0 : steady
    readonly property int launcherCloseDuration: reducedMotion ? 0 : quick
    readonly property int launcherFadeInDuration: quick
    readonly property int launcherFadeOutDuration: quick
    readonly property int launcherResizeDuration: reducedMotion ? 0 : brief
    readonly property real launcherInitialScale: reducedMotion ? 1 : 0.985
    readonly property int launcherTravel: reducedMotion ? 0 : 8
    readonly property var launcherEnterCurve: popoutEnterCurve
    readonly property var launcherExitCurve: popoutExitCurve
}
