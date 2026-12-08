import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

// Tab Git di island (Kerja → Git): add, commit, push, pull, branch, merge, PR.
// Perintah git dijalankan bridge (git_ops.py); panel mengirim aksi dan
// menampilkan GitState / GitResult / GitMessage. Sinyal fx dipakai island
// untuk menganimasikan QBot sesuai aksi yang sedang berjalan.
Item {
    id: panel

    required property var host     // root HermesMochi
    required property var prefs    // JsonAdapter settings (gitRepo)

    // QBot di panel kiri bereaksi: started(aksi) saat mulai, finished(aksi, ok, konflik) saat selesai.
    signal started(string action)
    signal finished(string action, bool ok, bool conflict)

    readonly property var theme: host.theme
    property var repos: []
    property var repoState: null
    property bool busy: false
    property string activity: ""            // aksi yang sedang berjalan (push, pull, commit, …)
    property string busyText: ""
    property string result: ""
    property bool resultOk: true
    property string view: "files"           // files | repos | branches | pr
    property string prBase: ""
    property string prUrl: ""
    property string mergeConfirm: ""
    property bool pushConfirm: false
    readonly property bool typing: message.activeFocus || newBranch.activeFocus || prTitle.activeFocus || prBody.activeFocus

    readonly property string path: prefs.gitRepo
    readonly property var files: repoState && repoState.path === path ? repoState.files : []
    readonly property int stagedCount: files.filter(f => f.staged).length
    readonly property bool protectedBranch: !!repoState && (repoState.branch === "main" || repoState.branch === "master")
    readonly property var localBranches: repoState ? repoState.branches : []
    readonly property var remoteOnly: repoState ? repoState.remote_branches.filter(
        b => repoState.branches.indexOf(b.substring(b.indexOf("/") + 1)) < 0) : []

    // ---- API ----
    function activate() {
        host.sendQuietCommand({action: "git_repos"});
        if (path) refresh();
    }
    function focusMessage() { view = "files"; message.forceActiveFocus(); }

    readonly property var actionNames: ({git_commit: "commit", git_push: "push", git_pull: "pull", git_merge: "merge",
                                         git_pr: "pr", git_switch: "switch", git_suggest: "suggest",
                                         git_merge_abort: "merge_abort", git_stage: "stage", git_state: "state"})

    function send(action, extra, label) {
        if (!path) { report(false, "Pilih repo dulu"); return; }
        busy = true;
        busyText = label || "";
        activity = actionNames[action] || "";
        if (activity !== "state" && activity !== "stage") started(activity);
        let payload = Object.assign({action: action, path: path}, extra || {});
        host.sendQuietCommand(payload, msg => {
            // Hanya error validasi yang kembali di sini; hasil git datang lewat GitResult.
            if (!msg.ok) {
                let act = panel.activity;
                panel.busy = false;
                panel.activity = "";
                panel.report(false, msg.message);
                panel.finished(act, false, false);
            }
        });
    }
    function refresh() { send("git_state", {}, "Memuat…"); }
    function report(ok, text) { resultOk = ok; result = text || ""; }

    function selectRepo(repoPath) {
        prefs.gitRepo = repoPath;
        repoState = null;
        prUrl = "";
        view = "files";
        refresh();
    }

    function toggleFile(file) { send("git_stage", {files: [file.path], staged: !file.staged}); }
    function stageAll(on) { send("git_stage", {files: "all", staged: on}); }

    function commit() {
        let text = message.text.trim();
        if (!text) { report(false, "Tulis pesan commit dulu"); message.forceActiveFocus(); return; }
        send("git_commit", {message: text, all: stagedCount === 0}, "Commit…");
    }

    function push() {
        if (protectedBranch && !pushConfirm) {
            pushConfirm = true;
            confirmReset.restart();
            report(false, "Push langsung ke " + repoState.branch + "? Klik Push lagi untuk yakin");
            return;
        }
        pushConfirm = false;
        send("git_push", {}, "Push…");
    }

    function switchBranch(name) { send("git_switch", {branch: name}, "Pindah branch…"); view = "files"; }

    function createBranch() {
        let name = newBranch.text.trim();
        if (!name) { report(false, "Tulis nama branch baru"); newBranch.forceActiveFocus(); return; }
        send("git_switch", {branch: name, create: true}, "Membuat branch…");
        newBranch.text = "";
        view = "files";
    }

    function mergeBranch(name) {
        if (protectedBranch && mergeConfirm !== name) {
            mergeConfirm = name;
            confirmReset.restart();
            report(false, "Merge " + name + " ke " + repoState.branch + "? Klik Merge lagi untuk yakin");
            return;
        }
        mergeConfirm = "";
        send("git_merge", {branch: name}, "Merge…");
        view = "files";
    }

    function openPr() {
        if (!repoState) return;
        let candidates = localBranches.filter(b => b !== repoState.branch);
        prBase = candidates.indexOf(repoState.default_branch) >= 0 ? repoState.default_branch : (candidates[0] || "");
        prTitle.text = repoState.last_subject || repoState.branch;
        prBody.text = "";
        view = "pr";
        prTitle.forceActiveFocus();
    }

    function createPr() {
        if (!prBase) { report(false, "Pilih base branch"); return; }
        if (!prTitle.text.trim()) { report(false, "Judul PR kosong"); prTitle.forceActiveFocus(); return; }
        prUrl = "";
        send("git_pr", {base: prBase, title: prTitle.text.trim(), body: prBody.text.trim()}, "Membuat PR…");
        view = "files";
    }

    function handleEvent(msg) {
        switch (msg.event) {
        case "GitRepos":
            repos = msg.repos || [];
            if (repos.length && !repos.some(r => r.path === path)) selectRepo(repos[0].path);
            break;
        case "GitState":
            if (msg.path !== path) break;
            repoState = msg;
            if (activity === "state" || activity === "stage") { busy = false; activity = ""; }
            break;
        case "GitResult": {
            let act = activity || msg.action;
            busy = false;
            activity = "";
            report(msg.ok, msg.message);
            if (msg.ok && msg.action === "commit") message.text = "";
            if (msg.action === "pr" && msg.url) prUrl = msg.url;
            // Add/unstage terlalu sering untuk dirayakan; QBot hanya bereaksi bila gagal.
            if (act !== "stage" || !msg.ok) finished(act, msg.ok, !msg.ok && (msg.message || "").indexOf("Konflik") === 0);
            break;
        }
        case "GitMessage":
            if (msg.reset) message.text = "";
            message.text += msg.text || "";
            break;
        }
    }

    Timer { id: confirmReset; interval: 8000; onTriggered: { panel.pushConfirm = false; panel.mergeConfirm = ""; } }

    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool accent: false
        property bool enabledChip: true
        signal clicked()
        implicitWidth: chipText.implicitWidth + 18
        implicitHeight: 24
        radius: 7
        opacity: enabledChip ? 1 : 0.4
        color: accent ? (chipHover.hovered ? Qt.lighter(panel.theme.accent, 1.1) : panel.theme.accent)
                      : (chipHover.hovered ? panel.theme.surface1 : panel.theme.surface0)
        border.width: 1
        border.color: accent ? "transparent" : panel.theme.surface1
        scale: chipTap.pressed ? 0.94 : 1
        Behavior on scale { NumberAnimation { duration: 80 } }
        UiText {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            color: chip.accent ? panel.theme.base : panel.theme.text
            font.pixelSize: 11
            font.bold: true
        }
        HoverHandler { id: chipHover; cursorShape: chip.enabledChip ? Qt.PointingHandCursor : Qt.ArrowCursor }
        TapHandler { id: chipTap; enabled: chip.enabledChip && !panel.busy; onTapped: chip.clicked() }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 5

        // ---- Header: repo · branch · jalur commit ke origin ----
        RowLayout {
            Layout.fillWidth: true
            spacing: 5
            Chip {
                label: (panel.repoState ? panel.repoState.name : (panel.path ? panel.path.split("/").pop() : "Pilih repo")) + " ▾"
                onClicked: panel.view = panel.view === "repos" ? "files" : "repos"
            }
            Chip {
                visible: !!panel.repoState
                label: panel.repoState ? "⎇ " + (panel.repoState.branch || "HEAD terlepas") + " ▾" : ""
                color: panel.protectedBranch ? Qt.rgba(0.96, 0.62, 0.04, 0.16) : panel.theme.surface0
                border.color: panel.protectedBranch ? "#f59e0b" : panel.theme.surface1
                onClicked: panel.view = panel.view === "branches" ? "files" : "branches"
            }

            // Jalur: titik commit lokal (↑) berjalan ke awan origin saat push, turun saat pull.
            Item {
                id: track
                Layout.fillWidth: true
                implicitHeight: 24
                readonly property int ahead: panel.repoState ? panel.repoState.ahead : 0
                readonly property int behind: panel.repoState ? panel.repoState.behind : 0
                readonly property bool moving: panel.activity === "push" || panel.activity === "pull" || panel.activity === "pr"

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 4
                    width: parent.width - 30
                    height: 2
                    radius: 1
                    color: panel.theme.surface1
                }
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 6
                    spacing: 5
                    Repeater {
                        model: Math.min(track.ahead, 6)
                        Rectangle {
                            width: 8; height: 8; radius: 4
                            color: panel.theme.accent
                            scale: 0
                            Component.onCompleted: popIn.start()
                            NumberAnimation on scale { id: popIn; running: false; to: 1; duration: 380; easing.type: Easing.OutBack; easing.overshoot: 3 }
                        }
                    }
                }
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: cloud.left
                    anchors.rightMargin: 4
                    spacing: 4
                    Repeater {
                        model: Math.min(track.behind, 5)
                        Rectangle { width: 7; height: 7; radius: 3.5; color: "#38bdf8" }
                    }
                }
                // Paket yang bolak-balik selama push/pull berjalan
                Rectangle {
                    id: packet
                    visible: track.moving
                    width: 12; height: 12; radius: 3
                    anchors.verticalCenter: parent.verticalCenter
                    color: panel.activity === "pull" ? "#38bdf8" : panel.theme.accent
                    rotation: x * 2
                    SequentialAnimation on x {
                        running: track.moving
                        loops: Animation.Infinite
                        NumberAnimation {
                            from: panel.activity === "pull" ? track.width - 32 : 4
                            to: panel.activity === "pull" ? 4 : track.width - 32
                            duration: 700
                            easing.type: Easing.InOutQuad
                        }
                    }
                }
                UiText {
                    id: cloud
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: "☁"
                    color: panel.repoState && panel.repoState.has_remote ? panel.theme.textDim : panel.theme.overlay
                    font.pixelSize: 17
                    SequentialAnimation on scale {
                        running: track.moving
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) cloud.scale = 1
                        NumberAnimation { to: 1.25; duration: 350; easing.type: Easing.OutQuad }
                        NumberAnimation { to: 1; duration: 350; easing.type: Easing.InQuad }
                    }
                }
                ToolTip.visible: trackHover.hovered && !!panel.repoState
                ToolTip.text: panel.repoState ? (track.ahead + " commit belum di-push · " + track.behind + " commit baru di origin") : ""
                HoverHandler { id: trackHover }
            }
            Chip { label: "⟳"; onClicked: panel.refresh() }
        }

        // ---- Pilih repo ----
        ListView {
            id: repoList
            visible: panel.view === "repos"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 2
            model: panel.repos
            delegate: Rectangle {
                required property var modelData
                width: repoList.width
                height: 26
                radius: 7
                color: modelData.path === panel.path ? panel.theme.surface0 : (repoHover.hovered ? panel.theme.mantle : "transparent")
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    UiText { text: modelData.name; color: panel.theme.text; font.pixelSize: 12; font.bold: true }
                    UiText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        text: modelData.path.replace(/^\/home\/[^/]+/, "~")
                        color: panel.theme.subtext0
                        font.pixelSize: 10
                        elide: Text.ElideLeft
                    }
                }
                HoverHandler { id: repoHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: panel.selectRepo(modelData.path) }
            }
        }

        // ---- Branch ----
        ColumnLayout {
            visible: panel.view === "branches"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                spacing: 5
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 26
                    radius: 7
                    color: panel.theme.mantle
                    border.width: 1
                    border.color: newBranch.activeFocus ? panel.theme.surface2 : panel.theme.surface1
                    TextField {
                        id: newBranch
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 12
                        placeholderText: "Branch baru, mis. fitur/login"
                        placeholderTextColor: panel.theme.subtext0
                        color: panel.theme.text
                        background: null
                        verticalAlignment: TextInput.AlignVCenter
                        leftPadding: 0; rightPadding: 0; topPadding: 0; bottomPadding: 0
                        Keys.onReturnPressed: panel.createBranch()
                        Keys.onEnterPressed: panel.createBranch()
                        Keys.onEscapePressed: event => { panel.view = "files"; event.accepted = true; }
                    }
                }
                Chip { label: "Buat & pindah"; accent: true; onClicked: panel.createBranch() }
            }
            ListView {
                id: branchList
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 1
                model: panel.localBranches.concat(panel.remoteOnly)
                delegate: Rectangle {
                    id: branchRow
                    required property var modelData
                    readonly property bool current: !!panel.repoState && modelData === panel.repoState.branch
                    readonly property bool remote: panel.localBranches.indexOf(modelData) < 0
                    width: branchList.width
                    height: 26
                    radius: 7
                    color: current ? panel.theme.surface0 : (branchHover.hovered ? panel.theme.mantle : "transparent")
                    HoverHandler { id: branchHover }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 2
                        spacing: 5
                        UiText {
                            text: branchRow.current ? "●" : (branchRow.remote ? "☁" : "⎇")
                            color: branchRow.current ? "#22c55e" : panel.theme.subtext0
                            font.pixelSize: 11
                        }
                        UiText {
                            Layout.fillWidth: true
                            text: branchRow.modelData + (branchRow.current ? "  (aktif)" : "")
                            color: branchRow.current ? panel.theme.text : panel.theme.textDim
                            font.pixelSize: 12
                            font.bold: branchRow.current
                            elide: Text.ElideMiddle
                        }
                        Chip {
                            visible: !branchRow.current && branchHover.hovered
                            implicitHeight: 21
                            label: "Pindah"
                            onClicked: panel.switchBranch(branchRow.modelData)
                        }
                        Chip {
                            visible: !branchRow.current && !!panel.repoState && !!panel.repoState.branch
                                     && (branchHover.hovered || panel.mergeConfirm === branchRow.modelData)
                            implicitHeight: 21
                            label: panel.mergeConfirm === branchRow.modelData ? "Yakin merge?" : "Merge ke " + panel.repoState.branch
                            onClicked: panel.mergeBranch(branchRow.modelData)
                        }
                    }
                }
            }
        }

        // ---- Pull request ----
        ColumnLayout {
            visible: panel.view === "pr"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 5
            Flow {
                Layout.fillWidth: true
                spacing: 5
                UiText {
                    text: "PR " + (panel.repoState ? panel.repoState.branch : "") + " →"
                    color: panel.theme.subtext1
                    font.pixelSize: 11
                    font.bold: true
                    height: 21
                    verticalAlignment: Text.AlignVCenter
                }
                Repeater {
                    model: panel.repoState ? panel.localBranches.filter(b => b !== panel.repoState.branch) : []
                    Chip {
                        required property var modelData
                        implicitHeight: 21
                        label: modelData
                        accent: modelData === panel.prBase
                        onClicked: panel.prBase = modelData
                    }
                }
            }
            UiText {
                visible: panel.protectedBranch
                Layout.fillWidth: true
                text: "Kamu di " + (panel.repoState ? panel.repoState.branch : "") + ": buat branch fitur dulu (klik chip branch)."
                color: "#f59e0b"
                font.pixelSize: 11
                elide: Text.ElideRight
            }
            Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 26
                    radius: 7
                    color: panel.theme.mantle
                    border.width: 1
                    border.color: prTitle.activeFocus ? panel.theme.surface2 : panel.theme.surface1
                    TextField {
                        id: prTitle
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 12
                        placeholderText: "Judul PR"
                        placeholderTextColor: panel.theme.subtext0
                        color: panel.theme.text
                        background: null
                        verticalAlignment: TextInput.AlignVCenter
                        leftPadding: 0; rightPadding: 0; topPadding: 0; bottomPadding: 0
                        Keys.onReturnPressed: panel.createPr()
                        Keys.onEnterPressed: panel.createPr()
                        Keys.onEscapePressed: event => { panel.view = "files"; event.accepted = true; }
                    }
                }
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 7
                color: panel.theme.mantle
                border.width: 1
                border.color: prBody.activeFocus ? panel.theme.surface2 : panel.theme.surface1
                TextArea {
                    id: prBody
                    anchors.fill: parent
                    renderType: Text.NativeRendering
                    font.family: "Roboto"
                    font.pixelSize: 12
                    wrapMode: TextEdit.Wrap
                    placeholderText: "Deskripsi (opsional)"
                    placeholderTextColor: panel.theme.subtext0
                    color: panel.theme.text
                    background: null
                    topPadding: 5; bottomPadding: 5
                    Keys.onEscapePressed: event => { panel.view = "files"; event.accepted = true; }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                UiText {
                    Layout.fillWidth: true
                    text: panel.repoState && (!panel.repoState.upstream || panel.repoState.ahead) ? "Branch di-push dulu otomatis." : ""
                    color: panel.theme.subtext0
                    font.pixelSize: 10
                }
                Chip { label: "Batal"; onClicked: panel.view = "files" }
                Chip { label: "Buat PR"; accent: true; enabledChip: !!panel.prBase && !panel.protectedBranch; onClicked: panel.createPr() }
            }
        }

        // ---- Perubahan + commit ----
        ColumnLayout {
            visible: panel.view === "files"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 4

            Rectangle {
                visible: !!panel.repoState && panel.repoState.merging
                Layout.fillWidth: true
                implicitHeight: 28
                radius: 7
                color: Qt.rgba(0.97, 0.44, 0.44, 0.12)
                border.width: 1
                border.color: "#f87171"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 2
                    UiText {
                        Layout.fillWidth: true
                        text: "Konflik merge: perbaiki file merah lalu commit"
                        color: "#fca5a5"
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                    Chip { implicitHeight: 22; label: "Batalkan merge"; onClicked: panel.send("git_merge_abort", {}, "Membatalkan…") }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                UiText {
                    text: "PERUBAHAN (" + panel.files.length + ")"
                    color: panel.theme.subtext0
                    font.pixelSize: 10
                    font.bold: true
                }
                Item { Layout.fillWidth: true }
                UiText {
                    visible: panel.busy
                    text: panel.busyText
                    color: panel.theme.subtext0
                    font.pixelSize: 10
                }
                UiText {
                    visible: panel.files.length > 0 && !panel.busy
                    text: panel.stagedCount === panel.files.length ? "Unstage semua" : "Add semua"
                    color: panel.theme.accent
                    font.pixelSize: 10
                    font.bold: true
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler { enabled: !panel.busy; onTapped: panel.stageAll(panel.stagedCount !== panel.files.length) }
                }
            }

            UiText {
                visible: panel.files.length === 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: !panel.path ? "Pilih repo" : !panel.repoState ? "Memuat…"
                    : "Bersih ✓ · " + (panel.repoState.last_subject || "")
                color: panel.theme.subtext0
                font.pixelSize: 11
                elide: Text.ElideRight
            }

            ListView {
                id: fileList
                visible: panel.files.length > 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 0
                model: panel.files
                delegate: Rectangle {
                    id: fileRow
                    required property var modelData
                    width: fileList.width
                    height: 22
                    radius: 5
                    color: fileHover.hovered ? panel.theme.mantle : "transparent"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 7
                        Rectangle {
                            width: 13; height: 13; radius: 3
                            color: fileRow.modelData.staged ? panel.theme.accent : "transparent"
                            border.width: 1.5
                            border.color: fileRow.modelData.staged ? panel.theme.accent : panel.theme.surface2
                            Behavior on color { ColorAnimation { duration: 120 } }
                            UiText {
                                anchors.centerIn: parent
                                visible: fileRow.modelData.staged
                                text: "✓"
                                color: panel.theme.base
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                        UiText {
                            Layout.preferredWidth: 42
                            text: fileRow.modelData.kind
                            color: fileRow.modelData.conflict ? "#f87171"
                                 : fileRow.modelData.kind === "baru" ? "#22c55e"
                                 : fileRow.modelData.kind === "hapus" ? "#f87171" : "#f59e0b"
                            font.pixelSize: 9
                            font.bold: true
                        }
                        UiText {
                            Layout.fillWidth: true
                            text: fileRow.modelData.path
                            color: fileRow.modelData.staged ? panel.theme.text : panel.theme.textDim
                            font.pixelSize: 11
                            elide: Text.ElideMiddle
                        }
                    }
                    HoverHandler { id: fileHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { enabled: !panel.busy; onTapped: panel.toggleFile(fileRow.modelData) }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Math.max(30, Math.min(58, message.contentHeight + 12))
                radius: 7
                color: panel.theme.mantle
                border.width: 1
                border.color: message.activeFocus ? panel.theme.surface2 : panel.theme.surface1
                Flickable {
                    id: messageFlick
                    anchors.fill: parent
                    contentHeight: message.implicitHeight
                    clip: true
                    TextArea.flickable: TextArea {
                        id: message
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 12
                        wrapMode: TextEdit.Wrap
                        topPadding: 6; bottomPadding: 6
                        placeholderText: panel.stagedCount === 0 && panel.files.length
                                         ? "Pesan commit… (semua file ikut)" : "Pesan commit…  Ctrl+Enter"
                        placeholderTextColor: panel.theme.subtext0
                        color: panel.theme.text
                        background: null
                        Keys.onPressed: event => {
                            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                && (event.modifiers & Qt.ControlModifier)) {
                                panel.commit();
                                event.accepted = true;
                            }
                        }
                    }
                }
            }
        }

        // ---- Aksi ----
        RowLayout {
            visible: panel.view === "files"
            Layout.fillWidth: true
            spacing: 5
            Chip { label: "✨"; enabledChip: panel.files.length > 0; onClicked: panel.send("git_suggest", {}, "Menulis pesan…") }
            Chip {
                label: panel.stagedCount ? "Commit " + panel.stagedCount : "Commit semua"
                accent: true
                enabledChip: panel.files.length > 0
                onClicked: panel.commit()
            }
            Item { Layout.fillWidth: true }
            Chip { visible: !!panel.repoState && panel.repoState.github; label: "PR"; onClicked: panel.openPr() }
            Chip {
                label: "Pull" + (panel.repoState && panel.repoState.behind ? " ↓" + panel.repoState.behind : "")
                enabledChip: !!panel.repoState && !!panel.repoState.upstream
                onClicked: panel.send("git_pull", {}, "Pull…")
            }
            Chip {
                label: (panel.pushConfirm ? "Yakin push?" : "Push") + (panel.repoState && panel.repoState.ahead ? " ↑" + panel.repoState.ahead : "")
                enabledChip: !!panel.repoState && panel.repoState.has_remote && !!panel.repoState.branch
                onClicked: panel.push()
            }
        }

        // Hasil terakhir / link PR
        RowLayout {
            Layout.fillWidth: true
            visible: panel.result !== "" || panel.prUrl !== ""
            spacing: 5
            UiText {
                Layout.fillWidth: true
                text: panel.prUrl && panel.resultOk ? panel.result + " · " + panel.prUrl : panel.result
                color: panel.resultOk ? "#22c55e" : "#f87171"
                font.pixelSize: 11
                elide: Text.ElideRight
            }
            Chip { visible: panel.prUrl !== ""; implicitHeight: 20; label: "Buka PR"; onClicked: Qt.openUrlExternally(panel.prUrl) }
        }
    }
}
