pragma Singleton
import QtQuick
QtObject {
    property QtObject nodes: QtObject {
        property var values: []
    }
    property int setObjectsCalls: 0
}
