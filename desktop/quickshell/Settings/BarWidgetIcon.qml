pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Use the same mark in the preview, the widget list and under the pointer.
// The catalogue prefixes plugin keys, even for a plugin named "assistant".
Loader {
    id: icon

    required property var entry
    required property real size
    required property color color

    width: size
    height: size
    sourceComponent: entry?.key === "assistant" ? orb : symbol

    Component {
        id: orb
        AssistantOrb {
            objectName: "settingsAssistantOrb"
            followActivity: true
        }
    }

    Component {
        id: symbol
        Sym {
            name: icon.entry?.glyph || "extension"
            size: icon.size
            color: icon.color
        }
    }
}
