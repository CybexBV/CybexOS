pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../Common"
import "../Panes"

// Search: catalogue apps by name, summary, maker and category first, then
// sandboxed apps from Flathub, then everything else in the machine's full
// package set.
PageScroll {
    id: root

    property bool allFlathub: false
    readonly property var flathubShown: allFlathub ? Software.flathubHits : Software.flathubHits.slice(0, 6)
    readonly property bool flathubSettled: Software.flathubOn && !Software.flathubSearching
    readonly property bool moreSettled: !Software.moreBusy && Software.moreQuery === Software.query.trim()

    objectName: "softwareSearchPage"

    Connections {
        target: Software
        function onQueryChanged() { root.allFlathub = false; }
    }

    CardGrid {
        visible: Software.appResults.length > 0
        Repeater {
            model: Software.appResults
            delegate: AppCard {
                required property var modelData
                objectName: "softwareSearchApp"
                Layout.fillWidth: true
                Layout.fillHeight: true
                app: modelData
            }
        }
    }
    Notice {
        visible: Software.appResults.length === 0
        glyph: "search"
        title: I18n.format("Nothing in the catalogue called “%1”", [Software.query.trim()])
        text: Software.flathubOn ? (OsBase.arch ? I18n.tr("Flathub and Arch Linux are searched too.")
                : I18n.tr("Flathub and NixOS are searched too."))
            : OsBase.arch ? I18n.tr("Arch Linux is searched too.") : I18n.tr("NixOS is searched too.")
    }

    PaneCaption {
        objectName: "softwareFlathubMore"
        visible: Software.flathubOn
        text: I18n.tr("On Flathub")
        link: !root.allFlathub && Software.flathubHits.length > root.flathubShown.length
            ? I18n.format("All %1", [Software.flathubHits.length]) : ""
        onFollowed: root.allFlathub = true
    }
    BusyLine {
        visible: Software.flathubOn && Software.flathubSearching && Software.flathubHits.length === 0
        text: I18n.tr("Searching Flathub…")
    }
    Quiet {
        objectName: "softwareFlathubSearchError"
        visible: root.flathubSettled && Software.flathubError !== ""
        text: Software.flathubError
        color: Theme.redText
    }
    Quiet {
        visible: root.flathubSettled && Software.flathubError === ""
            && Software.flathubQuery === Software.query.trim() && Software.flathubHits.length === 0
        text: I18n.tr("No other Flathub apps match.")
    }
    CardGrid {
        visible: Software.flathubOn && root.flathubShown.length > 0
        Repeater {
            model: Software.flathubOn ? root.flathubShown : []
            delegate: FlathubCard {
                required property var modelData
                objectName: "softwareFlathubResult"
                Layout.fillWidth: true
                Layout.fillHeight: true
                entry: modelData
            }
        }
    }
    Quiet {
        visible: Software.flathubOn && root.flathubShown.length > 0
        topPadding: Theme.scaled(6)
        text: I18n.tr("They install right away, without a restart, for your account only. Each runs in a sandbox and updates apart from the system.")
    }

    PaneCaption {
        text: OsBase.arch ? I18n.tr("Everything else in Arch Linux") : I18n.tr("Everything else in NixOS")
    }
    BusyLine {
        visible: Software.moreBusy && Software.morePackages.length === 0
        text: OsBase.arch ? I18n.tr("Searching Arch Linux packages…")
            : I18n.tr("Searching NixOS packages… The first search takes a minute while the list is built.")
    }
    Quiet {
        visible: Software.moreError !== "" && !Software.moreBusy
        text: Software.moreError
        color: Theme.redText
    }
    Quiet {
        visible: root.moreSettled && Software.moreError === "" && Software.morePackages.length === 0
        text: I18n.tr("No other packages match.")
    }
    PaneGroup {
        visible: Software.morePackages.length > 0
        Repeater {
            model: Software.morePackages
            delegate: PackageRow {
                required property var modelData
                objectName: "softwarePackageResult"
                result: modelData
            }
        }
    }
    Quiet {
        visible: Software.morePackages.length > 0
        topPadding: Theme.scaled(6)
        text: (Software.moreTotal > Software.moreResults.length
            ? I18n.format("Showing %1 of %2.", [Software.morePackages.length, Software.moreTotal]) + " " : "")
            + I18n.tr("Command-line tools, libraries and other apps. Each is checked before you can add it, so it arrives ready to use.")
    }
}
