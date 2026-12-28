pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers"
import "../Common/WallhavenHelpers.js" as WallhavenHelpers

// Presentation only. The picker supplies a validated item/details and owns
// the apply action, so this panel also fits a narrow welcome step.
Item {
    id: root
    property var item: null
    property var details: null
    property bool online: false
    property bool busy: false
    property int progress: 0
    property string error: ""
    signal useRequested()
    signal moreLikeRequested()
    // The surface under the panel, which the metadata's edge fades blend
    // into (Settings' window; a host on another surface passes its own).
    property color surfaceColor: Theme.appSurface
    readonly property var info: details || item
    // The previewed picture is the wallpaper already showing, from My
    // pictures or from Wallhaven: its button says "In use" and rests
    // (2026-11-24 review; it used to offer to apply it again).
    readonly property bool applied: item !== null && (item.fileName || "") !== ""
        && Settings.wall === item.fileName
    readonly property bool fits: item && item.width > 0 && OnlineWallpapers.screenSizes.every(screen =>
        item.width >= screen.width && item.height >= screen.height)
    function reveal(action) {
        if (!action.activeFocus)
            return;
        const y = action.mapToItem(content, 0, 0).y;
        scroll.contentY = Math.max(0, Math.min(y, Math.max(0, scroll.contentHeight - scroll.height)));
    }
    Flickable {
        id: scroll
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: useButton.top
        anchors.bottomMargin: Theme.controlSpacing
        contentHeight: content.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: content
            width: root.width
            spacing: Theme.controlSpacing
            PreviewFrame {
                width: parent.width
                height: width * 10 / 16
                radius: Theme.controlTileRadius
                color: Theme.controlTile
                surround: Theme.background
                outline: Settings.highContrast ? Theme.textMid : Theme.cardEdge
                Image {
                    anchors.fill: parent
                    source: !root.item ? "" : root.online
                        ? OnlineWallpapers.saved[root.item.fileName]
                            ? Wallpaper.url(Wallpaper.dir + "/" + root.item.fileName) : root.item.thumb
                        : root.item.path
                    asynchronous: true
                    fillMode: Image.PreserveAspectCrop
                    sourceSize.width: 600
                }
            }
            Text {
                width: parent.width
                text: root.item ? root.item.label || root.item.fileName : I18n.tr("Select a wallpaper to preview")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            Text {
                width: parent.width
                visible: root.item !== null
                text: root.item && root.item.width > 0 ? WallhavenHelpers.describe(root.item) : ""
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
            Text {
                width: parent.width
                visible: root.item !== null && root.item.width > 0 && OnlineWallpapers.screenSizes.length > 0
                text: root.fits ? I18n.tr("Fits your displays") : I18n.tr("Smaller than your displays")
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: root.fits ? Theme.textMid : Theme.amber
            }
            Text {
                visible: root.item !== null && (root.info.colors || []).length > 0
                width: parent.width
                text: I18n.tr("Colours in this image")
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
            Flow {
                width: parent.width
                spacing: 5
                Repeater {
                    model: root.info ? root.info.colors || [] : []
                    Rectangle {
                        required property string modelData
                        width: 21; height: 21; radius: 6
                        color: modelData
                        border.width: 1
                        border.color: Theme.stroke
                        Accessible.role: Accessible.StaticText
                        Accessible.name: I18n.format("Image colour %1", [modelData])
                    }
                }
            }
            // Live miniature Matugen theme preview card when palette extraction succeeded.
            Column {
                id: themePreview
                readonly property var variant: root.info && root.info.palette
                    ? (Theme.dark ? (root.info.palette.dark || root.info.palette.light)
                        : (root.info.palette.light || root.info.palette.dark))
                    : null
                visible: root.item !== null && variant !== null
                    && !!variant.background && !!variant.primary
                width: parent.width
                spacing: 6

                Text {
                    width: parent.width
                    text: I18n.tr("Theme palette preview")
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textMid
                }

                Rectangle {
                    width: parent.width
                    height: Theme.scaled(58)
                    radius: Theme.controlRowRadius
                    color: themePreview.variant && themePreview.variant.background
                        ? themePreview.variant.background : Theme.controlTile
                    border.width: 1
                    border.color: themePreview.variant && themePreview.variant.outline_variant
                        ? themePreview.variant.outline_variant : Theme.stroke

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 7
                        radius: Theme.concentricRadius(Theme.controlRowRadius, 7)
                        color: themePreview.variant && themePreview.variant.surface_container
                            ? themePreview.variant.surface_container : Theme.chip

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: 9
                            anchors.right: accentPill.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                width: parent.width
                                text: I18n.tr("Window surface")
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightSemibold
                                color: themePreview.variant && themePreview.variant.on_surface
                                    ? themePreview.variant.on_surface : Theme.textHi
                                elide: Text.ElideRight
                            }

                            Text {
                                width: parent.width
                                text: Theme.dark ? I18n.tr("Dark palette") : I18n.tr("Light palette")
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                color: themePreview.variant && themePreview.variant.on_surface_variant
                                    ? themePreview.variant.on_surface_variant : Theme.textMid
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            id: accentPill
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            height: Theme.scaled(22)
                            width: Math.max(Theme.scaled(36), accentWord.implicitWidth + Theme.scaled(12))
                            radius: height / 2
                            color: themePreview.variant && themePreview.variant.primary
                                ? themePreview.variant.primary : Theme.accent

                            Text {
                                id: accentWord
                                anchors.centerIn: parent
                                text: I18n.tr("Accent")
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightSemibold
                                color: themePreview.variant && themePreview.variant.on_primary
                                    ? themePreview.variant.on_primary : Theme.accentFg
                            }
                        }
                    }
                }
            }
            Text {
                width: parent.width
                visible: root.online && root.details && root.details.uploader !== ""
                text: root.details ? I18n.format("Uploaded by %1", [root.details.uploader]) : ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
            // Two whole lines at most, the rest elided: the list never runs
            // on into a line the panel's edge cuts through.
            Text {
                width: parent.width
                visible: root.online && root.details && root.details.tags.length > 0
                text: root.details ? root.details.tags.join(" · ") : ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
            SettingsAction {
                x: -sidePadding
                visible: root.online && root.details && root.details.source !== ""
                text: I18n.tr("Source")
                glyph: "open_in_new"
                Accessible.name: I18n.tr("Open wallpaper source")
                tooltip: root.details ? root.details.source : ""
                onActiveFocusChanged: root.reveal(this)
                onTriggered: Settings.openExternalUrl(root.details.source)
            }
            SettingsAction {
                x: -sidePadding
                visible: root.online && root.item !== null
                text: I18n.tr("View on Wallhaven")
                glyph: "open_in_new"
                onActiveFocusChanged: root.reveal(this)
                onTriggered: Settings.openExternalUrl(root.item.page)
            }
            SettingsAction {
                x: -sidePadding
                visible: root.online && root.item !== null
                text: I18n.tr("More like this")
                glyph: "search"
                onActiveFocusChanged: root.reveal(this)
                onTriggered: root.moreLikeRequested()
            }
            ProgressLine {
                visible: root.busy
                width: parent.width
                value: root.progress / 100
                accessibleName: I18n.tr("Download progress")
            }
            SettingsHint { width: parent.width; text: root.error; tone: "error" }
            Text {
                width: parent.width
                visible: root.online
                text: I18n.tr("Safe-for-work only. Images belong to their creators; check the source before reusing.")
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
        }
    }
    // More below the button's edge fades out rather than stopping in the
    // middle of a line of text.
    ScrollChrome {
        anchors.fill: scroll
        target: scroll
        edgeColor: root.surfaceColor
    }
    // The full label, or "Apply" where a narrow panel, a long translation or
    // large text would push it past the button's edges.
    SettingsAction {
        id: useButton
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        primary: true
        enabled: root.item !== null && !root.busy && !root.applied
        text: root.busy ? I18n.format("Downloading %1%", [root.progress])
            : root.applied ? I18n.tr("In use")
            : useLabel.advanceWidth + 24 <= width ? useLabel.text : I18n.tr("Apply")
        Accessible.name: root.busy || root.applied ? text : useLabel.text
        onTriggered: root.useRequested()
    }
    TextMetrics {
        id: useLabel
        text: I18n.tr("Use this wallpaper")
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        font.weight: Theme.weightSemibold
    }
}
