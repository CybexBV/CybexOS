pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Panes"

// The front page: apps worth a look, the apps that open things, what people
// install most, and the categories by what you want to do.
PageScroll {
    id: root

    readonly property var featured: Helpers.featured(Software.apps, Software.catalogue.featured || [])

    objectName: "softwareExplorePage"

    HeroCarousel {
        objectName: "softwareHero"
        width: parent.width
        visible: root.featured.length > 0
        apps: root.featured
    }

    DefaultsSection {}

    PaneCaption {
        text: I18n.tr("Popular")
        link: I18n.tr("See all")
        onFollowed: Software.openPopular()
    }
    CardGrid {
        Repeater {
            model: Helpers.popular(Software.apps, 6)
            delegate: AppCard {
                required property var modelData
                objectName: "softwarePopularApp"
                Layout.fillWidth: true
                Layout.fillHeight: true
                app: modelData
            }
        }
    }

    PaneCaption {
        text: I18n.tr("By what you want to do")
    }
    CardGrid {
        most: 4
        least: Theme.scaled(125)
        Repeater {
            model: Software.categories
            delegate: CategoryTile {
                required property var modelData
                objectName: "softwareCategory"
                Layout.fillWidth: true
                Layout.fillHeight: true
                category: modelData
            }
        }
    }
}
