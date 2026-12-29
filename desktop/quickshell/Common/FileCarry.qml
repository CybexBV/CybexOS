import QtQuick
import "ShelfHelpers.js" as Helpers

// Out of the shell and into another window, as files. `piece` is what is
// taken hold of; its `Drag.onDragFinished` has to set Shelf.dragging back, and
// so has whatever draws it when it goes away: nobody hears the end of a drag
// whose piece is gone, and the island waits for it.
DragHandler {
    id: carry

    required property Item piece
    required property var paths

    // The file stays where it is; what moves is a picture of it.
    target: null
    dragThreshold: Theme.px(6)
    onActiveChanged: {
        if (!active)
            return;
        const item = piece;
        item.grabToImage(result => {
            item.Drag.imageSource = result.url;
            item.Drag.hotSpot = Qt.point(item.width / 2, item.height / 2);
            item.Drag.supportedActions = Qt.CopyAction | Qt.MoveAction | Qt.LinkAction;
            item.Drag.proposedAction = Qt.CopyAction;
            item.Drag.dragType = Drag.Automatic;
            item.Drag.mimeData = { "text/uri-list": Helpers.uriList(carry.paths) };
            Shelf.dragging = true;
            item.Drag.active = true;
        });
    }
}
