import QtQuick

// Stub PwObjectTracker that synchronously updates `ready`, `properties` and
// `audio` on ref/unref, reproducing the feedback into PipeWire-derived QML
// bindings that triggers a binding-loop warning when `objects` depends on them.
QtObject {
    id: tracker
    property var objects: []
    property var bound: []

    function refNode(node) {
        if (!node || typeof node.refCount !== "number")
            return;
        node.refCount += 1;
        if (node.refCount === 1 && typeof node.applyBound === "function")
            node.applyBound(true);
    }

    function unrefNode(node) {
        if (!node || typeof node.refCount !== "number")
            return;
        node.refCount -= 1;
        if (node.refCount === 0 && typeof node.applyBound === "function")
            node.applyBound(false);
    }

    onObjectsChanged: {
        Pipewire.setObjectsCalls += 1;
        const next = Array.isArray(objects) ? objects.slice() : [];
        const previous = bound;
        bound = next;
        for (const node of next) {
            if (previous.indexOf(node) === -1)
                refNode(node);
        }
        for (const node of previous) {
            if (next.indexOf(node) === -1)
                unrefNode(node);
        }
    }

    Component.onDestruction: {
        const previous = bound;
        bound = [];
        for (const node of previous)
            unrefNode(node);
    }
}
