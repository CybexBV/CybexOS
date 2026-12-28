pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../../Common"

// The cards in two columns, each in the one that is shorter when its turn
// comes. Cards are made a few at a time as they come within reach, so a panel
// with hundreds of notes opens as fast as one with ten.
Item {
    id: root

    // The ids in order, and the notes they belong to.
    property var ids: []
    property var records: []
    required property NoteTones tones
    property double now: 0
    // How far down cards are wanted: a screen past what shows.
    property real reach: 0
    readonly property var byId: {
        const found = {};
        for (const record of records)
            found[record.id] = record;
        return found;
    }

    readonly property int firstMade: 12
    property int made: firstMade
    property bool glides: false
    property real full: 0

    signal opened(string id)
    signal removed(string id)
    signal pinToggled(string id)
    signal ticked(string id, int line)
    signal leftUp()
    signal reached(real top, real bottom)

    implicitHeight: full

    // As it should be at once: the panel is about to show.
    function start() {
        glides = false;
        made = firstMade;
        place();
    }

    function cardAt(index: int): NoteCard {
        return index >= 0 && index < cards.count ? cards.itemAt(index) as NoteCard : null;
    }

    function place() {
        const ends = [0, 0];
        const gap = Theme.controlGap;
        for (let i = 0; i < cards.count; i++) {
            const card = cardAt(i);
            if (!card)
                continue;
            card.settle();
            const side = ends[0] <= ends[1] ? 0 : 1;
            if (!root.glides)
                card.glides = false;
            card.side = side;
            card.x = side * (card.width + gap);
            card.y = ends[side];
            card.glides = root.glides;
            ends[side] += card.implicitHeight + gap;
        }
        full = Math.max(0, Math.max(ends[0], ends[1]) - gap);
    }

    function schedule() {
        Qt.callLater(place);
    }

    function focusCard(index) {
        made = Math.max(made, Math.min(ids.length, index + 1));
        // It may be new, and has to lie somewhere before anyone looks for it.
        place();
        const card = cardAt(index);
        if (card)
            card.forceActiveFocus();
        return card !== null;
    }

    // Up and down stay in a column; left and right go to the card that starts
    // beside this one.
    function step(from, key) {
        const card = cardAt(from);
        if (!card)
            return;
        const across = key === Qt.Key_Left || key === Qt.Key_Right;
        if (across && card.side === (key === Qt.Key_Left ? 0 : 1))
            return;
        let best = -1;
        let least = Infinity;
        for (let i = 0; i < cards.count; i++) {
            const other = cardAt(i);
            if (!other || (other.side === card.side) === across)
                continue;
            const away = other.y - card.y;
            if (!across && (key === Qt.Key_Down ? away <= 0 : away >= 0))
                continue;
            if (Math.abs(away) < least) {
                least = Math.abs(away);
                best = i;
            }
        }
        if (best >= 0)
            focusCard(best);
        else if (key === Qt.Key_Up)
            leftUp();
    }

    onWidthChanged: schedule()

    // A few in every frame until there is enough.
    Timer {
        interval: 16
        repeat: true
        running: root.visible && root.made < root.ids.length && root.full < root.reach
        onTriggered: root.made += 4
    }

    Repeater {
        id: cards

        model: ScriptModel {
            values: root.ids.slice(0, root.made)
        }

        onItemAdded: root.schedule()
        onItemRemoved: root.schedule()

        delegate: NoteCard {
            id: card

            required property string modelData
            required property int index

            objectName: "note-" + index
            record: root.byId[modelData]
            tones: root.tones
            now: root.now
            width: (root.width - Theme.controlGap) / 2
            onImplicitHeightChanged: root.schedule()
            onOpened: root.opened(modelData)
            onRemoved: root.removed(modelData)
            onPinToggled: root.pinToggled(modelData)
            onTicked: line => root.ticked(modelData, line)
            onStepped: key => root.step(index, key)
            onReached: root.reached(y, y + height)
        }
    }
}
