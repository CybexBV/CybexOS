import QtQuick

// The top of a step: its one very large line, and under it, in fog, what the
// step is for. Both stand where every step has them; a longer translation is
// set a little smaller.
Item {
    property alias title: heading.text
    property alias lead: lead.text
    // amber when it says what stops the step.
    property alias leadTone: lead.tone
    x: Kiosk.px(56)
    y: Kiosk.px(110)
    width: Kiosk.px(1168)
    KioskHeading { id: heading; width: parent.width }
    KioskText {
        id: lead
        y: Kiosk.px(91)
        width: parent.width
        size: 20
        tone: "fog"
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Math.round(Kiosk.px(15))
        elide: Text.ElideRight
    }
}
