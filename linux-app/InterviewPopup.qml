import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// Popup Interview Assist: jendela layer-shell sendiri di pojok kanan atas,
// bisa digeser dan diperkecil. interview.py merekam lawan bicara, Whisper
// mentranskrip, LLM menulis saran jawaban yang tampil di sini secara streaming.
//
// Sengaja 2D saja: View3D (QCoreBot) di window kedua membuat QBot crash.
// Fokus keyboard tidak diambil, supaya Zoom/Meet tetap menerima ketikan.
PanelWindow {
    id: pop

    required property var host     // root HermesMochi: theme, sendBridgeCommand
    required property var prefs    // JsonAdapter settings

    readonly property var theme: host.theme

    // ---- state dari bridge ----
    property bool open: false
    property bool minimized: false
    property string phase: "idle"            // idle | loading | listening | error
    property string message: ""
    property string profilePath: ""
    property string logPath: ""
    property real level: 0
    property bool speaking: false
    property bool thinking: false
    property var transcript: []              // [{seq, text, time}] terbaru di akhir
    property var answers: []                 // [{qid, question, text, done, error}] terbaru di awal
    property int answerIndex: 0              // 0 = terbaru
    property bool showTranscript: true
    readonly property bool running: phase === "loading" || phase === "listening"
    readonly property var shown: answers.length > answerIndex ? answers[answerIndex] : null
    readonly property bool intro: !running && transcript.length === 0 && answers.length === 0
    readonly property color stateTint: phase === "listening" ? (speaking ? "#ef4444" : "#22c55e")
                                     : phase === "loading" ? "#f59e0b"
                                     : phase === "error" ? "#ef4444" : theme.overlay
    readonly property string statusText: phase === "listening"
        ? (thinking ? "Menyusun jawaban…" : speaking ? "Lawan bicara berbicara…" : "Mendengarkan")
        : phase === "loading" ? (message || "Menyiapkan…")
        : phase === "error" ? (message || "Gagal memulai")
        : "Belum merekam"

    // ---- jendela ----
    screen: host.screen
    visible: open
    anchors { top: true; right: true }
    margins { top: prefs.interviewTop; right: prefs.interviewRight }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qbot-interview"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    color: "transparent"
    implicitWidth: minimized ? 320 : 420
    implicitHeight: card.implicitHeight

    // ---- API untuk HermesMochi ----
    function show() {
        open = true;
        minimized = false;
        host.sendBridgeCommand({ action: "interview_status" });
    }

    function toggle() {
        if (open) hide();
        else show();
    }

    // Tutup = berhenti merekam juga; untuk tetap merekam pakai perkecil.
    function hide() {
        if (running) stop();
        open = false;
    }

    function start() {
        transcript = [];
        answers = [];
        answerIndex = 0;
        thinking = false;
        // Asisten suara "halo qbot" dijeda supaya tidak menyahut di tengah interview.
        if (prefs.voice) host.sendBridgeCommand({ action: "voice_stop" });
        host.sendBridgeCommand({ action: "interview_start", source: prefs.interviewSource, auto: prefs.interviewAuto,
                                 language: prefs.interviewLang });
    }

    function stop() {
        host.sendBridgeCommand({ action: "interview_stop" });
        if (prefs.voice) host.sendBridgeCommand({ action: "voice_start" });
    }

    function answerNow() {
        thinking = true;
        host.sendBridgeCommand({ action: "interview_answer" });
    }

    function setAuto(on) {
        prefs.interviewAuto = on;
        if (running) host.sendBridgeCommand({ action: "interview_auto", enabled: on });
    }

    function copy(text) {
        Quickshell.execDetached(["wl-copy", "--", text]);
    }

    function handleEvent(msg) {
        switch (msg.event) {
        case "InterviewStatus":
            phase = msg.state || "idle";
            message = msg.message || "";
            profilePath = msg.profile || profilePath;
            logPath = msg.log || logPath;
            if (msg.auto !== undefined) prefs.interviewAuto = msg.auto !== false;
            if (!running) { level = 0; speaking = false; thinking = false; }
            // Rekaman berjalan tapi popup tertutup (mis. dimulai lewat IPC): tampilkan.
            if (running && !open) { open = true; minimized = false; }
            break;
        case "InterviewLevel":
            level = Number(msg.level) || 0;
            speaking = !!msg.speaking;
            break;
        case "InterviewTranscript":
            transcript = transcript.concat([{ seq: msg.seq, text: msg.text || "", time: msg.time || "" }]).slice(-60);
            break;
        case "InterviewThinking":
            // Jawaban mulai disusun. Kartu setengah jadi yang tergantikan (pertanyaan
            // ternyata berlanjut) dibuang supaya riwayat tidak penuh potongan.
            answers = answers.filter(a => a.done);
            answerIndex = 0;
            thinking = true;
            break;
        case "InterviewAnswer": {
            let list = answers.slice();
            let idx = list.findIndex(a => a.qid === msg.qid);
            if (msg.skipped) {
                if (idx >= 0) list.splice(idx, 1);
            } else {
                let item = { qid: msg.qid, question: msg.question || "", text: msg.text || "",
                             done: !!msg.done, error: msg.error || "" };
                if (idx >= 0) list[idx] = item;
                else { list.unshift(item); answerIndex = 0; }
            }
            answers = list.slice(0, 20);
            if (answerIndex >= answers.length) answerIndex = 0;
            thinking = !msg.done;
            if (msg.done && !msg.skipped && !msg.error && msg.text) host.playSound("pop");
            break;
        }
        }
    }

    // Model kadang tetap menulis markdown (**tebal**, ## judul); tampilkan sebagai teks biasa.
    function plain(text) {
        return (text || "").replace(/\*\*|__/g, "").replace(/^#+\s*/gm, "").replace(/^\s*[*•]\s+/gm, "- ");
    }

    // Kalimat inti (baris pertama) untuk tampilan kecil.
    function coreLine(text) {
        return plain(text).split("\n").map(l => l.trim()).filter(l => l.length > 0)[0] || "";
    }

    // ---- geser jendela lewat header (mengubah margin layer-shell) ----
    function dragBy(dx, dy) {
        let sw = screen ? screen.width : 1920, sh = screen ? screen.height : 1080;
        prefs.interviewRight = Math.round(Math.max(0, Math.min(sw - width, prefs.interviewRight - dx)));
        prefs.interviewTop = Math.round(Math.max(0, Math.min(sh - 60, prefs.interviewTop + dy)));
    }

    component DragArea: MouseArea {
        property real lastX: 0
        property real lastY: 0
        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        // Posisi global = posisi lokal + asal jendela; asal ikut bergeser saat margin berubah,
        // jadi selisih dihitung di koordinat layar supaya tidak bergetar.
        function globalPos(mouse) {
            let p = mapToItem(card, mouse.x, mouse.y);
            let originX = (pop.screen ? pop.screen.width : 1920) - pop.prefs.interviewRight - pop.width;
            return Qt.point(originX + p.x, pop.prefs.interviewTop + p.y);
        }
        onPressed: mouse => { let g = globalPos(mouse); lastX = g.x; lastY = g.y; }
        onPositionChanged: mouse => {
            if (!pressed) return;
            let g = globalPos(mouse);
            pop.dragBy(g.x - lastX, g.y - lastY);
            g = globalPos(mouse);
            lastX = g.x; lastY = g.y;
        }
    }

    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool active: false
        property bool enabledChip: true
        property color tint: pop.theme.accent
        signal clicked()
        implicitWidth: chipText.implicitWidth + 18
        implicitHeight: 26
        radius: 8
        opacity: enabledChip ? 1 : 0.45
        color: active ? Qt.rgba(tint.r, tint.g, tint.b, 0.18) : (chipMouse.containsMouse && enabledChip ? pop.theme.surface1 : "transparent")
        border.color: active ? Qt.rgba(tint.r, tint.g, tint.b, 0.7) : pop.theme.surface1
        Behavior on color { ColorAnimation { duration: 120 } }
        UiText {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            color: chip.active ? pop.theme.text : pop.theme.subtext1
            font.pixelSize: 11
            font.bold: chip.active
        }
        MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: chip.enabledChip
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    component LinkText: UiText {
        id: link
        signal clicked()
        color: linkMouse.containsMouse ? pop.theme.text : pop.theme.subtext1
        font.pixelSize: 11
        MouseArea {
            id: linkMouse
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: link.clicked()
        }
    }

    // Titik status + level suara
    component StatusDot: Rectangle {
        width: 10; height: 10; radius: 5
        color: pop.stateTint
        SequentialAnimation on opacity {
            running: pop.running
            loops: Animation.Infinite
            onRunningChanged: if (!running) parent.opacity = 1
            NumberAnimation { to: 0.35; duration: 700; easing.type: Easing.InOutSine }
            NumberAnimation { to: 1.0; duration: 700; easing.type: Easing.InOutSine }
        }
    }

    Rectangle {
        id: card
        width: pop.width
        implicitHeight: pop.minimized ? 48 : body.implicitHeight + 28
        radius: pop.minimized ? 24 : 16
        color: pop.theme.base
        border.color: pop.running ? Qt.rgba(pop.stateTint.r, pop.stateTint.g, pop.stateTint.b, 0.55) : pop.theme.surface1
        Behavior on border.color { ColorAnimation { duration: 200 } }

        // ================= tampilan kecil =================
        RowLayout {
            visible: pop.minimized
            anchors.fill: parent
            anchors.leftMargin: 18
            anchors.rightMargin: 10
            spacing: 10

            StatusDot {}
            UiText {
                Layout.fillWidth: true
                text: pop.shown && pop.shown.text ? pop.coreLine(pop.shown.text) : pop.statusText
                color: pop.shown && pop.shown.text ? pop.theme.text : pop.theme.subtext1
                font.pixelSize: 12
                elide: Text.ElideRight
            }
            Chip { label: "Buka"; onClicked: pop.minimized = false }
        }
        // Seluruh pill kecil bisa digeser kecuali tombol Buka
        DragArea {
            visible: pop.minimized
            anchors.fill: parent
            anchors.rightMargin: 70
            z: -1
        }

        // ================= tampilan penuh =================
        ColumnLayout {
            id: body
            visible: !pop.minimized
            x: 14
            y: 14
            width: parent.width - 28
            spacing: 10

            // Header: status, level, perkecil, tutup. Bisa digeser.
            Item {
                Layout.fillWidth: true
                implicitHeight: 28

                DragArea { anchors.fill: parent }

                RowLayout {
                    anchors.fill: parent
                    spacing: 8

                    StatusDot {}
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        UiText { text: "Interview Assist"; color: pop.theme.text; font.pixelSize: 13; font.bold: true }
                        UiText {
                            Layout.fillWidth: true
                            text: pop.statusText
                            color: pop.phase === "error" ? "#fca5a5" : pop.theme.subtext0
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }
                    // Level suara: 5 batang
                    Row {
                        visible: pop.running
                        spacing: 2
                        Repeater {
                            model: 5
                            Rectangle {
                                required property int index
                                anchors.verticalCenter: parent.verticalCenter
                                width: 3
                                height: 4 + 12 * Math.max(0, Math.min(1, pop.level * 1.6 - index * 0.2))
                                radius: 1.5
                                color: pop.speaking ? "#ef4444" : "#22c55e"
                                Behavior on height { NumberAnimation { duration: 120 } }
                            }
                        }
                    }
                    LinkText { text: "—"; font.pixelSize: 14; onClicked: pop.minimized = true }
                    LinkText { text: "✕"; font.pixelSize: 13; onClicked: pop.hide() }
                }
            }

            // Kontrol: sumber audio, auto-jawab, mulai/stop
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Chip {
                    label: "Online"
                    active: pop.prefs.interviewSource === "system"
                    enabledChip: !pop.running
                    onClicked: pop.prefs.interviewSource = "system"
                }
                Chip {
                    label: "Tatap muka"
                    active: pop.prefs.interviewSource === "mic"
                    enabledChip: !pop.running
                    onClicked: pop.prefs.interviewSource = "mic"
                }
                Chip {
                    label: "Auto"
                    tint: "#22c55e"
                    active: pop.prefs.interviewAuto
                    onClicked: pop.setAuto(!pop.prefs.interviewAuto)
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    implicitWidth: startText.implicitWidth + 24
                    implicitHeight: 28
                    radius: 8
                    color: pop.running ? (startMouse.containsMouse ? "#991b1b" : "#7f1d1d")
                                       : (startMouse.containsMouse ? "#fcd34d" : "#fbbf24")
                    Behavior on color { ColorAnimation { duration: 120 } }
                    UiText {
                        id: startText
                        anchors.centerIn: parent
                        text: pop.running ? "■  Stop" : "●  Mulai"
                        color: pop.running ? "#fecaca" : "#1c1917"
                        font.pixelSize: 11
                        font.bold: true
                    }
                    MouseArea {
                        id: startMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pop.running ? pop.stop() : pop.start()
                    }
                }
            }

            // Bahasa pewawancara: Otomatis memilih Inggris/Indonesia per kalimat.
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                UiText { text: "Bahasa"; color: pop.theme.subtext0; font.pixelSize: 11; rightPadding: 4 }
                Repeater {
                    model: [{key: "", label: "Otomatis"}, {key: "en", label: "English"}, {key: "id", label: "Indonesia"}]
                    Chip {
                        required property var modelData
                        label: modelData.label
                        tint: "#38bdf8"
                        active: pop.prefs.interviewLang === modelData.key
                        enabledChip: !pop.running
                        onClicked: pop.prefs.interviewLang = modelData.key
                    }
                }
                Item { Layout.fillWidth: true }
            }

            // Petunjuk sebelum sesi pertama
            ColumnLayout {
                visible: pop.intro
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: [
                        {n: "1", body: "Online: rekam suara Zoom / Meet dari speaker. Tatap muka: rekam mikrofon."},
                        {n: "2", body: "Pakai headset di mode Online supaya suaramu sendiri tidak ikut terekam."},
                        {n: "3", body: "Isi profil / CV supaya jawabannya sesuai dirimu, bukan kerangka [isi: …]."}
                    ]
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 8
                        Rectangle {
                            Layout.alignment: Qt.AlignTop
                            width: 18; height: 18; radius: 9
                            color: Qt.rgba(0.96, 0.62, 0.04, 0.18)
                            UiText { anchors.centerIn: parent; text: modelData.n; color: "#fbbf24"; font.pixelSize: 10; font.bold: true }
                        }
                        UiText {
                            Layout.fillWidth: true
                            text: modelData.body
                            color: pop.theme.subtext1
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }

            // Kartu saran jawaban
            Rectangle {
                visible: !pop.intro
                Layout.fillWidth: true
                implicitHeight: answerCol.implicitHeight + 24
                radius: 12
                color: pop.theme.surface0
                border.color: pop.thinking ? "#f59e0b" : pop.theme.surface1
                Behavior on border.color { ColorAnimation { duration: 200 } }

                ColumnLayout {
                    id: answerCol
                    x: 12
                    y: 12
                    width: parent.width - 24
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        UiText { text: "Saran jawaban"; color: "#fbbf24"; font.pixelSize: 10; font.bold: true }
                        Item { Layout.fillWidth: true }
                        LinkText {
                            visible: pop.answers.length > 1
                            text: "‹"
                            font.pixelSize: 14
                            color: pop.answerIndex < pop.answers.length - 1 ? pop.theme.textDim : pop.theme.surface2
                            onClicked: if (pop.answerIndex < pop.answers.length - 1) pop.answerIndex += 1
                        }
                        UiText {
                            visible: pop.answers.length > 1
                            text: (pop.answers.length - pop.answerIndex) + " / " + pop.answers.length
                            color: pop.theme.subtext0
                            font.pixelSize: 10
                        }
                        LinkText {
                            visible: pop.answers.length > 1
                            text: "›"
                            font.pixelSize: 14
                            color: pop.answerIndex > 0 ? pop.theme.textDim : pop.theme.surface2
                            onClicked: if (pop.answerIndex > 0) pop.answerIndex -= 1
                        }
                        LinkText {
                            id: copyLink
                            property bool copied: false
                            visible: !!pop.shown && !!pop.shown.text && pop.shown.done
                            text: copied ? "Tersalin" : "Salin"
                            onClicked: { pop.copy(pop.plain(pop.shown.text)); copied = true; copiedTimer.restart(); }
                            Timer { id: copiedTimer; interval: 1500; onTriggered: copyLink.copied = false }
                        }
                    }

                    // Pertanyaan yang dijawab
                    UiText {
                        visible: !!pop.shown && !!pop.shown.question
                        Layout.fillWidth: true
                        text: pop.shown ? "“" + pop.shown.question + "”" : ""
                        color: pop.theme.subtext0
                        font.pixelSize: 11
                        font.italic: true
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                    }

                    // Jawaban; panjang → bisa digulir
                    Flickable {
                        id: answerFlick
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(answerText.implicitHeight, 280)
                        contentHeight: answerText.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        UiText {
                            id: answerText
                            width: answerFlick.width
                            wrapMode: Text.Wrap
                            lineHeight: 1.15
                            font.pixelSize: pop.shown && pop.shown.text ? 14 : 12
                            color: pop.shown && pop.shown.error ? "#fca5a5"
                                 : pop.shown && pop.shown.text ? pop.theme.text : pop.theme.subtext0
                            text: {
                                let a = pop.shown;
                                if (a && a.error) return a.error;
                                if (a && a.text) return pop.plain(a.text);
                                if (pop.thinking) return "Menyusun jawaban…";
                                if (pop.phase === "loading") return "Memuat model Whisper. Pertama kali bisa beberapa detik.";
                                return pop.prefs.interviewAuto ? "Jawaban muncul otomatis begitu lawan bicara selesai bertanya."
                                                               : "Auto mati. Tekan Jawab setelah lawan bicara bertanya.";
                            }
                        }
                    }

                    RowLayout {
                        visible: pop.running
                        Layout.fillWidth: true
                        Item { Layout.fillWidth: true }
                        Chip {
                            label: pop.thinking ? "Menyusun…" : (pop.shown && pop.shown.done ? "Jawab ulang" : "Jawab sekarang")
                            enabledChip: pop.transcript.length > 0 && !pop.thinking
                            tint: "#fbbf24"
                            active: true
                            onClicked: pop.answerNow()
                        }
                    }
                }
            }

            // Transkrip lawan bicara
            ColumnLayout {
                visible: !pop.intro
                Layout.fillWidth: true
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    LinkText {
                        text: (pop.showTranscript ? "▾ " : "▸ ") + "Transkrip (" + pop.transcript.length + ")"
                        font.bold: true
                        onClicked: pop.showTranscript = !pop.showTranscript
                    }
                    Item { Layout.fillWidth: true }
                    LinkText {
                        visible: pop.transcript.length > 0
                        text: "Salin semua"
                        onClicked: pop.copy(pop.transcript.map(t => "[" + t.time + "] " + t.text).join("\n"))
                    }
                }

                ListView {
                    id: transcriptList
                    visible: pop.showTranscript
                    Layout.fillWidth: true
                    Layout.preferredHeight: 130
                    clip: true
                    spacing: 6
                    model: pop.transcript
                    boundsBehavior: Flickable.StopAtBounds
                    onCountChanged: positionViewAtEnd()
                    delegate: RowLayout {
                        required property var modelData
                        width: transcriptList.width
                        spacing: 8
                        UiText {
                            Layout.alignment: Qt.AlignTop
                            text: modelData.time.slice(0, 5)
                            color: pop.theme.overlay
                            font.pixelSize: 10
                            font.family: "JetBrains Mono"
                        }
                        UiText {
                            Layout.fillWidth: true
                            text: modelData.text
                            color: pop.theme.textDim
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                    }
                    UiText {
                        anchors.centerIn: parent
                        visible: pop.transcript.length === 0
                        text: pop.running ? "Menunggu suara…" : "Kosong"
                        color: pop.theme.subtext0
                        font.pixelSize: 11
                    }
                }
            }

            // Footer: profil & log
            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                LinkText {
                    text: "Edit profil / CV"
                    onClicked: Quickshell.execDetached(["xdg-open", pop.profilePath
                        || (Quickshell.env("HOME") + "/.config/hermes-coucou/interview_profile.md")])
                }
                LinkText {
                    visible: !!pop.logPath
                    text: "Buka transkrip"
                    onClicked: Quickshell.execDetached(["xdg-open", pop.logPath])
                }
                Item { Layout.fillWidth: true }
            }
        }
    }
}
