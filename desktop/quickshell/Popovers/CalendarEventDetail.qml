pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Lazy-loaded event detail view for DaySheetPopover. Constructed only when an
// event is clicked and torn down on return or popover close.
Column {
    id: root

    required property DaySheetPopover sheet
    spacing: Theme.scaled(10)

    Item {
        id: detailHeader
        width: parent.width
        height: Theme.inlineActionHeight

        ActionButton {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            label: I18n.tr("Back")
            hPadding: 14
            fill: "transparent"
            tint: Theme.textMid
            onTriggered: root.sheet.returnToAgenda()
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(6)

            Rectangle {
                visible: root.sheet.activeEvent !== null && root.sheet.activeEvent.readonly
                height: Theme.scaled(26)
                width: roLabel.implicitWidth + Theme.scaled(16)
                radius: Theme.chipRadius
                color: Theme.tile
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    id: roLabel
                    anchors.centerIn: parent
                    text: I18n.tr("Read-only")
                    font.family: Theme.fontLabel
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightMedium
                    color: Theme.textFaint
                }
            }

            ActionButton {
                visible: root.sheet.activeEvent !== null && !root.sheet.activeEvent.readonly
                label: I18n.tr("Edit")
                hPadding: 16
                tint: Theme.accentText
                fill: Theme.accentBgSoft
                enabled: !Calendar.mutating
                onTriggered: root.sheet.beginEdit(root.sheet.activeEvent)
            }

            ActionButton {
                visible: root.sheet.activeEvent !== null && !root.sheet.activeEvent.readonly
                label: I18n.tr("Delete")
                hPadding: 14
                tint: Theme.redText
                fill: Theme.redBgSoft
                enabled: !Calendar.mutating
                onTriggered: {
                    Calendar.clearMutationError();
                    root.sheet.deleteConfirming = !root.sheet.deleteConfirming;
                }
            }
        }
    }

    Item {
        width: parent.width
        height: Math.max(1, root.height - detailHeader.height
            - detailFooter.height - root.spacing * 2)

        Flickable {
            id: detailFlick
            anchors.fill: parent
            contentWidth: width
            contentHeight: detailColumn.implicitHeight + Theme.scaled(6)
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            clip: true

            Column {
                id: detailColumn
                width: Math.max(0, detailFlick.width - Theme.scaled(10))
                spacing: Theme.scaled(12)

                // Title and calendar badge
                Row {
                    width: parent.width
                    spacing: Theme.scaled(10)

                    Rectangle {
                        width: 4
                        height: Math.max(Theme.scaled(36), detailHeroCol.implicitHeight)
                        radius: 2
                        color: root.sheet.activeEvent
                            ? root.sheet.activeEvent.color : Theme.accent
                    }

                    Column {
                        id: detailHeroCol
                        width: Math.max(0, parent.width - Theme.scaled(14))
                        spacing: Theme.scaled(6)

                        Text {
                            width: parent.width
                            text: root.sheet.activeEvent ? root.sheet.activeEvent.summary : ""
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.heading
                            font.weight: Theme.weightBold
                            color: Theme.textHi
                        }

                        Rectangle {
                            height: Theme.scaled(24)
                            width: calPillRow.implicitWidth + Theme.scaled(14)
                            radius: Theme.pillRadius
                            color: Theme.chip

                            Row {
                                id: calPillRow
                                anchors.centerIn: parent
                                spacing: Theme.scaled(6)

                                Rectangle {
                                    width: Theme.scaled(7)
                                    height: Theme.scaled(7)
                                    radius: width / 2
                                    color: root.sheet.activeEvent
                                        ? root.sheet.activeEvent.color : Theme.accent
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.sheet.activeEvent
                                        ? root.sheet.activeEvent.calendar : ""
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                    font.weight: Theme.weightMedium
                                    color: Theme.textMid
                                }
                            }
                        }
                    }
                }

                // Inline delete confirmation
                Rectangle {
                    visible: root.sheet.deleteConfirming && root.sheet.activeEvent !== null
                    width: parent.width
                    height: deleteConfirmCol.implicitHeight + Theme.scaled(20)
                    radius: Theme.cardRadius
                    color: Theme.redBgSoft
                    border.width: 1
                    border.color: Theme.redBorder

                    Column {
                        id: deleteConfirmCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.scaled(10)
                        spacing: Theme.scaled(8)

                        Text {
                            width: parent.width
                            text: root.sheet.activeEvent && root.sheet.activeEvent.recurring
                                ? I18n.tr("Delete recurring event?")
                                : I18n.tr("Delete this event?")
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: Theme.weightSemibold
                            color: Theme.redText
                        }

                        Flow {
                            width: parent.width
                            spacing: Theme.scaled(6)

                            ActionButton {
                                visible: root.sheet.activeEvent !== null
                                    && root.sheet.activeEvent.recurring
                                label: Calendar.mutating
                                    ? I18n.tr("Deleting…") : I18n.tr("This event")
                                hPadding: 14
                                tint: Theme.redText
                                fill: Theme.redBg
                                enabled: !Calendar.mutating
                                onTriggered: root.sheet.confirmDelete("this")
                            }

                            ActionButton {
                                visible: root.sheet.activeEvent !== null
                                    && root.sheet.activeEvent.recurring
                                label: I18n.tr("All events")
                                hPadding: 14
                                tint: Theme.redText
                                fill: Theme.redBg
                                enabled: !Calendar.mutating
                                onTriggered: root.sheet.confirmDelete("all")
                            }

                            ActionButton {
                                visible: root.sheet.activeEvent !== null
                                    && !root.sheet.activeEvent.recurring
                                label: Calendar.mutating
                                    ? I18n.tr("Deleting…") : I18n.tr("Confirm delete")
                                hPadding: 16
                                tint: Theme.redText
                                fill: Theme.redBg
                                enabled: !Calendar.mutating
                                onTriggered: root.sheet.confirmDelete("all")
                            }

                            ActionButton {
                                label: I18n.tr("Cancel")
                                hPadding: 14
                                tint: Theme.textMid
                                fill: Theme.chip
                                enabled: !Calendar.mutating
                                onTriggered: root.sheet.deleteConfirming = false
                            }
                        }
                    }
                }

                // Mutation error
                Text {
                    visible: Calendar.mutationError !== ""
                    width: parent.width
                    text: Calendar.mutationError
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.redText
                }

                // Date & time metadata
                Row {
                    width: parent.width
                    spacing: Theme.scaled(9)

                    Sym {
                        name: "schedule"
                        size: Theme.iconSmall + 2
                        color: Theme.textFaint
                        y: Theme.scaled(2)
                    }

                    Column {
                        width: Math.max(0, parent.width - Theme.scaled(26))
                        spacing: 2

                        Text {
                            width: parent.width
                            text: root.sheet.formatEventTimeRange(root.sheet.activeEvent)
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: Theme.weightMedium
                            color: Theme.textHi
                        }

                        Text {
                            visible: root.sheet.activeEvent !== null
                                && root.sheet.activeEvent.recurring
                            width: parent.width
                            text: root.sheet.recurrenceLabel(root.sheet.activeEvent)
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            color: Theme.textFaint
                        }
                    }
                }

                // Location
                Row {
                    visible: root.sheet.activeEvent !== null
                        && root.sheet.activeEvent.location !== ""
                    width: parent.width
                    spacing: Theme.scaled(9)

                    Sym {
                        name: "place"
                        size: Theme.iconSmall + 2
                        color: Theme.textFaint
                        y: Theme.scaled(2)
                    }

                    Text {
                        width: Math.max(0, parent.width - Theme.scaled(26))
                        text: root.sheet.activeEvent ? root.sheet.activeEvent.location : ""
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }
                }

                // Safe https:// meeting link
                Row {
                    visible: root.sheet.activeMeetingUrl !== ""
                    width: parent.width
                    spacing: Theme.scaled(9)

                    Sym {
                        name: "link"
                        size: Theme.iconSmall + 2
                        color: Theme.textFaint
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    ActionButton {
                        label: I18n.tr("Open link")
                        hPadding: 14
                        tint: Theme.accentText
                        fill: Theme.accentBgSoft
                        onTriggered: {
                            Popouts.close();
                            AppEnvironment.run(["xdg-open", root.sheet.activeMeetingUrl]);
                        }
                    }
                }

                // Attendees
                Row {
                    visible: root.sheet.attendeesSummary(root.sheet.activeEvent) !== ""
                    width: parent.width
                    spacing: Theme.scaled(9)

                    Sym {
                        name: "group"
                        size: Theme.iconSmall + 2
                        color: Theme.textFaint
                        y: Theme.scaled(2)
                    }

                    Text {
                        width: Math.max(0, parent.width - Theme.scaled(26))
                        text: root.sheet.attendeesSummary(root.sheet.activeEvent)
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }
                }

                // Description / Notes
                Rectangle {
                    visible: root.sheet.activeEvent !== null
                        && root.sheet.activeEvent.description !== ""
                    width: parent.width
                    height: detailNotesText.implicitHeight + Theme.scaled(20)
                    radius: Theme.cardRadius
                    color: Theme.tile

                    Text {
                        id: detailNotesText
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.scaled(10)
                        text: root.sheet.activeEvent ? root.sheet.activeEvent.description : ""
                        wrapMode: Text.Wrap
                        lineHeight: Theme.proseLineHeight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }
                }
            }
        }

        ScrollChrome {
            anchors.fill: detailFlick
            target: detailFlick
            edgeColor: root.sheet.surfaceColor
            thumbColor: Theme.accent
        }
    }

    Item {
        id: detailFooter
        width: parent.width
        height: Theme.scaled(30)

        HDivider {
            anchors.top: parent.top
            width: parent.width
        }

        ActionButton {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            label: I18n.tr("Open in Calendar")
            hPadding: 14
            fill: "transparent"
            tint: Theme.textLow
            onTriggered: {
                Popouts.close();
                if (root.sheet.activeEvent)
                    Calendar.openCalendar(root.sheet.activeEvent.startMs);
            }
        }
    }
}
