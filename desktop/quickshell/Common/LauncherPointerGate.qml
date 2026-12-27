import QtQuick

// Tells a pointer that moves from things that move under it. Rows and tiles
// scroll and change while someone types; the selection stays with the keys
// until the pointer really goes somewhere.
QtObject {
    id: root

    required property Item frame
    property real lastX: -1
    property real lastY: -1

    // The pointer is wherever it is when the launcher opens.
    function reset(): void {
        lastX = -1;
        lastY = -1;
    }

    function moved(area, mouse): bool {
        const at = area.mapToItem(frame, mouse.x, mouse.y);
        const known = lastX >= 0;
        const far = Math.abs(at.x - lastX) + Math.abs(at.y - lastY) > 2;
        if (!known || far) {
            lastX = at.x;
            lastY = at.y;
        }
        return known && far;
    }
}
