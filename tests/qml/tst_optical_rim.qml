import QtQuick
import QtTest

// Why Common/OpticalRim.qml puts its HoverHandler on the card and not on the
// rim that lies over it: Qt gives hover to the topmost of overlapping siblings
// alone, also when its handler is not `blocking`. On the rim it left every
// button in the bar's panels, the launcher and the toasts without hover.
Item {
    id: top
    width: 300
    height: 200

    component Card: Item {
        property bool onCard: false
        property alias content: content
        property alias rim: rimHover
        width: 140
        height: 200

        MouseArea { id: content; anchors.fill: parent; hoverEnabled: true }
        Item {
            id: rim
            anchors.fill: parent
            z: 50
            HoverHandler { id: rimHover; parent: onCard ? rim.parent : rim; blocking: false }
        }
    }

    Card { id: over }
    Card { id: beside; x: 150; onCard: true }

    TestCase {
        name: "OpticalRim"
        when: windowShown

        function test_what_lies_under_the_rim_is_hovered() {
            mouseMove(beside, 40, 60);
            tryCompare(beside.rim, "hovered", true);
            verify(beside.content.containsMouse, "the content under a rim whose handler is on the card");
            compare(beside.rim.point.position, Qt.point(40, 60));
            mouseMove(over, 40, 60);
            tryCompare(over.rim, "hovered", true);
            verify(!beside.content.containsMouse);
            // When this starts to fail, Qt changed and the handler may go back.
            verify(!over.content.containsMouse, "a handler on the rim itself keeps hover from the content");
        }
    }
}
