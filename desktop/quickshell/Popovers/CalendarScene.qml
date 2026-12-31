import QtQuick
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// The selected local day, including events that started before midnight.
// Move the art into the surface's top padding without moving the date picker.
Item {
    id: root
    required property date date
    required property var events
    required property real inset
    readonly property bool celebration: (date.getMonth() === 11 && date.getDate() === 31)
        || (date.getMonth() === 0 && date.getDate() === 1)
    readonly property var day: CalendarHelpers.eventsInRange(events, Calendar.dayStart(date),
        new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1).getTime())
    readonly property var occasion: day.find(event => event.allDay && !CalendarHelpers.isLong(event))
    readonly property int count: day.filter(event => !event.allDay).length
    readonly property string summary: count === 1 ? I18n.tr("1 event")
        : count ? I18n.format("%1 events", [count]) : ""

    Item {
        y: -root.inset
        width: parent.width
        height: parent.height + root.inset
        clip: true

        Image {
            anchors.fill: parent
            source: !root.visible || root.celebration ? ""
                : root.date.getDay() % 2 ? "../assets/weather/sunrise.webp" : "../assets/weather/twilight.webp"
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: 1560
            asynchronous: true
        }

        // Draw the skyline only on New Year's Eve and New Year's Day.
        Loader {
            active: root.visible && root.celebration
            anchors.fill: parent
            sourceComponent: Canvas {
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.reset();
                    ctx.scale(width / 824, height / 132);
                    const sky = ctx.createLinearGradient(0, 0, 0, 105);
                    sky.addColorStop(0, "#151a40");
                    sky.addColorStop(0.55, "#434783");
                    sky.addColorStop(1, "#ef9282");
                    ctx.fillStyle = sky;
                    ctx.fillRect(0, 0, 824, 132);
                    let seed = 31;
                    function random() {
                        seed = seed * 16807 % 2147483647;
                        return seed / 2147483647;
                    }
                    ctx.fillStyle = "#ffdaac";
                    for (let i = 0; i < 100; ++i)
                        ctx.fillRect(824 * random(), 85 * random(), 1, 1);
                    for (const [cx, cy, r, color] of [[443, 47, 24, "#9cc9ff"], [628, 31, 43, "#ffcb94"],
                            [734, 56, 22, "#ffaab8"], [540, 28, 14, "#ffd3a0"]]) {
                        ctx.strokeStyle = color;
                        for (let j = 0; j < 46; ++j) {
                            const angle = j * Math.PI / 23;
                            const length = r * (0.52 + random() * 0.51);
                            const dx = Math.sin(angle) * length, dy = Math.cos(angle) * length;
                            ctx.globalAlpha = 0.25 + 0.6 * random();
                            ctx.lineWidth = 0.8;
                            ctx.beginPath();
                            ctx.moveTo(cx + dx * 0.2, cy + dy * 0.2);
                            ctx.quadraticCurveTo(cx + dx * 0.7, cy + dy * 0.65 - 4, cx + dx, cy + dy + 3);
                            ctx.stroke();
                            ctx.fillRect(cx + dx * 1.12, cy + dy * 1.12 + 4, 1.5, 1.5);
                        }
                    }
                    for (let x = 285; x < 824;) {
                        const w = Math.round(12 + random() * 13);
                        const tower = Math.abs(x - 495) < 9 || Math.abs(x - 675) < 9;
                        const y = tower ? 54 : 74 + Math.floor(random() * 16);
                        ctx.globalAlpha = 1;
                        ctx.fillStyle = random() < 0.5 ? "#131935" : "#232443";
                        ctx.fillRect(x, y, w, 101 - y);
                        ctx.beginPath();
                        ctx.moveTo(x, y + 1);
                        ctx.lineTo(x + w / 2, y - (tower ? 33 : 9));
                        ctx.lineTo(x + w, y + 1);
                        ctx.fill();
                        ctx.fillStyle = "#ffb976";
                        for (let v = y + 3; v < 97; v += 6)
                            for (let u = x + 3; u < x + w - 2; u += 5) {
                                ctx.globalAlpha = random() * 0.92;
                                ctx.fillRect(u, v, 2, 3);
                            }
                        x += w;
                    }
                    ctx.globalAlpha = 1;
                    ctx.fillStyle = "#1d2649";
                    ctx.fillRect(0, 100, 824, 32);
                    for (let k = 0; k < 260; ++k) {
                        ctx.globalAlpha = random() * 0.62;
                        ctx.fillStyle = k % 3 ? "#8196ec" : "#ffbc8f";
                        ctx.fillRect(300 + 524 * random(), 102 + 27 * random(), 1 + random() * 11, 0.8);
                    }
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#0d1327" }
                GradientStop { position: 0.38; color: "#d0111930" }
                GradientStop { position: 0.72; color: "transparent" }
            }
        }

        Column {
            x: root.inset
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width * 0.58
            spacing: Theme.px(3)
            Row {
                width: parent.width
                spacing: Theme.px(16)
                Text {
                    id: number
                    objectName: "calendarHeroDate"
                    text: I18n.formatDate(root.date, "d")
                    font.family: Theme.fontMenu
                    font.pixelSize: Math.min(Theme.type(69), root.height * 0.61)
                    font.weight: Theme.weightBold
                    color: "white"
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - number.width - parent.spacing
                    Text {
                        width: parent.width
                        text: I18n.formatDate(root.date, "dddd")
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.type(24)
                        font.weight: Theme.weightBold
                        color: "white"
                    }
                    Text {
                        width: parent.width
                        text: I18n.formatDate(root.date, "MMMM yyyy")
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        color: "#d8dced"
                    }
                }
            }
            Row {
                visible: root.summary !== "" || !!root.occasion
                width: parent.width
                spacing: Theme.px(8)
                Sym {
                    id: mark
                    color: "#ffcb84"
                    name: root.occasion ? "sparkles" : "calendar"
                    size: Theme.type(16)
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    width: parent.width - mark.width - parent.spacing
                    text: [root.occasion?.summary, root.summary].filter(Boolean).join("  ·  ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightMedium
                    color: "white"
                }
            }
        }
    }
}
