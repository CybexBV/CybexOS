import QtQuick

// Rows that belong to one thing — a plugin and its inline forms, an account
// and its calendar switch — kept together.
Item {
    id: root

    default property alias content: body.data

    implicitHeight: body.implicitHeight
    height: implicitHeight

    Column {
        id: body
        width: root.width
    }
}
