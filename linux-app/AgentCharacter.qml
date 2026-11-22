import QtQuick

// Avatar tiap code agent: "claude" | "hermes" | "opencode". Claude memakai maskot crab
// (assets/characters/claude.svg), Hermes & OpenCode memakai logo bulat.
// status mengikuti sesi agent: working = mengangguk naik-turun, waiting = miring
// gelisah + gelembung "!", error = abu-abu redup, lainnya diam.
Item {
    id: charItem
    property string kind: "claude"
    property int size: 32
    property string status: "idle"
    property bool animated: true
    width: size
    height: size

    readonly property bool working: animated && status === "working"
    readonly property bool waiting: animated && status === "waiting"

    // Claude: maskot crab pixel-art; Hermes & OpenCode: logo bulat (SourceLogo).
    Item {
        id: charImg
        width: charItem.size
        height: charItem.size
        transformOrigin: Item.Bottom
        opacity: charItem.status === "error" ? 0.55 : 1.0
        Behavior on opacity { NumberAnimation { duration: 200 } }

        Image {
            anchors.fill: parent
            visible: charItem.kind === "claude"
            source: charItem.kind === "claude" ? Qt.resolvedUrl("assets/characters/claude.svg") : ""
            sourceSize: Qt.size(charItem.size * 4, charItem.size * 4)
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
        }
        SourceLogo {
            anchors.centerIn: parent
            visible: charItem.kind !== "claude"
            kind: charItem.kind
            size: Math.round(charItem.size * 0.8)
        }

        // Mengangguk saat bekerja
        SequentialAnimation on y {
            running: charItem.working
            loops: Animation.Infinite
            onRunningChanged: if (!running) charImg.y = 0
            NumberAnimation { to: -charItem.size * 0.08; duration: 320; easing.type: Easing.OutQuad }
            NumberAnimation { to: 0; duration: 320; easing.type: Easing.InQuad }
            PauseAnimation { duration: 120 }
        }

        // Miring kiri-kanan saat menunggu jawaban
        SequentialAnimation on rotation {
            running: charItem.waiting
            loops: Animation.Infinite
            onRunningChanged: if (!running) charImg.rotation = 0
            NumberAnimation { to: -8; duration: 380; easing.type: Easing.InOutSine }
            NumberAnimation { to: 8; duration: 760; easing.type: Easing.InOutSine }
            NumberAnimation { to: 0; duration: 380; easing.type: Easing.InOutSine }
            PauseAnimation { duration: 500 }
        }
    }

    // Gelembung "!" saat butuh izin/jawaban
    Rectangle {
        id: waitBubble
        visible: charItem.status === "waiting" && charItem.size >= 22
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.rightMargin: -Math.round(charItem.size * 0.12)
        anchors.topMargin: -Math.round(charItem.size * 0.08)
        width: Math.max(11, Math.round(charItem.size * 0.36))
        height: width
        radius: width / 2
        color: "#f97316"
        border.width: 1.5
        border.color: "#1a1a1a"
        Text {
            anchors.centerIn: parent
            text: "!"
            color: "#ffffff"
            font.pixelSize: Math.round(parent.width * 0.72)
            font.bold: true
        }
        SequentialAnimation on scale {
            running: charItem.waiting
            loops: Animation.Infinite
            onRunningChanged: if (!running) waitBubble.scale = 1
            NumberAnimation { to: 1.18; duration: 420; easing.type: Easing.OutBack }
            NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
        }
    }
}
