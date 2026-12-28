pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Common/TablerGlyphs.js" as Tabler
import "../Panes"
import "../Popovers"

// A category: its parts, the ones worth a look, and every app in it, most
// popular first. Also "Popular": the whole catalogue in that order.
PageScroll {
    id: root

    property var entry: ({ kind: "category", id: "", sub: "" })
    readonly property var category: entry.kind === "category" ? Software.categoriesById[entry.id] || null : null
    readonly property string sub: entry.sub || ""
    // Every app of the category, made once: choosing a subcategory hides the
    // other cards instead of making the page and its cards again.
    readonly property var listed: Helpers.inCategory(Software.apps, category ? category.id : "", "")
    readonly property var picks: category ? Helpers.editorsChoice(Software.apps, Software.catalogue.featured || [], category.id, sub, 2) : []
    readonly property var parts: category ? [{ value: "", label: I18n.tr("All") }].concat((category.subcategories || [])
        .map(part => ({ value: part.id, label: Software.label(part.name) }))) : []

    objectName: "softwareCategoryPage"
    // inCategory()'s filter for the subcategory; its sort is stable, so the
    // cards shown keep the order a page for the subcategory alone had.
    function shows(app) { return sub === "" || app.subcategory === sub; }
    // A shorter list may end above the place the page was scrolled to.
    onSubChanged: Qt.callLater(root.returnToBounds)

    PageTitle {
        glyph: root.category ? Helpers.glyph(root.category.icon, Tabler.has) : "star"
        tint: root.category ? Helpers.categoryColour(root.category) : "#d98a1f"
        titleName: "softwareCategoryTitle"
        title: root.category ? Software.label(root.category.name) : I18n.tr("Popular")
        detail: root.category ? Software.label(root.category.summary) : I18n.tr("What people install most, by Flathub's count")
    }

    SegmentedChoice {
        id: choice
        objectName: "softwareSubcategories"
        visible: root.parts.length > 1
        width: natural ? naturalWidth : parent.width
        natural: naturalWidth <= root.innerWidth
        radius: Theme.controlMarkRadius
        trough: Theme.controlWell
        segmentHeight: Theme.scaled(26)
        labelPadding: Theme.scaled(19)
        accessibleName: root.category ? Software.label(root.category.name) : ""
        current: root.sub
        model: root.parts
        onChosen: value => Software.setSubcategory(value)
    }

    PaneCaption {
        visible: root.picks.length > 0
        text: I18n.tr("Worth a look")
    }
    CardGrid {
        visible: root.picks.length > 0
        Repeater {
            model: root.picks
            delegate: AppCard {
                required property var modelData
                objectName: "softwarePick"
                Layout.fillWidth: true
                Layout.fillHeight: true
                app: modelData
            }
        }
    }

    PaneCaption {
        visible: root.category !== null
        text: I18n.tr("All of them, most popular first")
    }
    CardGrid {
        Repeater {
            model: root.listed
            delegate: AppCard {
                required property var modelData
                objectName: "softwareAppRow"
                visible: root.shows(modelData)
                Layout.fillWidth: true
                Layout.fillHeight: true
                app: modelData
            }
        }
    }
    Quiet {
        visible: !root.listed.some(app => root.shows(app))
        text: I18n.tr("No apps here yet.")
    }
}
