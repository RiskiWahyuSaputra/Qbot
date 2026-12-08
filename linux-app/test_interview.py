import io
import struct
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import interview as iv


def tone(frames, amplitude):
    sample = struct.pack("<h", amplitude)
    return [sample * iv.FRAME for _ in range(frames)]


class FakeStream:
    """Seperti pipe parec: setelah data habis, read() menunggu sampai proses dihentikan."""
    def __init__(self, data, hold):
        self.data = io.BytesIO(data)
        self.hold = hold
        self.closed = threading.Event()

    def read(self, size):
        chunk = self.data.read(size)
        if not chunk and self.hold:
            self.closed.wait(5)
        return chunk


class FakeProc:
    def __init__(self, data, hold=True):
        self.stdout = FakeStream(data, hold)

    def terminate(self):
        self.stdout.closed.set()

    def wait(self, timeout=None):
        return 0

    def kill(self):
        pass


class SegmenterTest(unittest.TestCase):
    def run_frames(self, frames):
        seg = iv.Segmenter()
        out = []
        for frame in frames:
            result = seg.feed(frame, iv.frame_level(frame))
            if result is not None:
                out.append(result)
        return out

    def test_speech_then_silence_yields_one_segment_with_preroll(self):
        frames = tone(30, 0) + tone(40, 6000) + tone(40, 0)
        segments = self.run_frames(frames)
        self.assertEqual(len(segments), 1)
        total = len(segments[0]) // iv.FRAME_BYTES
        self.assertEqual(total, iv.PREROLL_FRAMES + 40 + iv.END_SILENCE_FRAMES)

    def test_short_click_is_dropped(self):
        self.assertEqual(self.run_frames(tone(20, 0) + tone(3, 8000) + tone(40, 0)), [])

    def test_long_speech_is_cut(self):
        segments = self.run_frames(tone(iv.MAX_SEGMENT_FRAMES * 2 + 5, 6000))
        self.assertEqual(len(segments), 2)


class AssistantTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.events = []
        self.lock = threading.Lock()
        self.prompts = []
        self.reply = ["Saya ", "punya 3 tahun ", "pengalaman Laravel."]

    def tearDown(self):
        self.tmp.cleanup()

    def emit(self, event):
        with self.lock:
            self.events.append(event)

    def llm(self, messages):
        self.prompts.append(messages)
        yield from self.reply

    def assistant(self, audio, hold=True):
        root = Path(self.tmp.name)
        return iv.InterviewAssistant(self.emit, transcriber=lambda pcm: "Ceritakan pengalaman Anda?",
                                     llm=self.llm, capture=lambda source: FakeProc(audio, hold),
                                     profile_path=root / "profile.md", log_dir=root / "logs", answer_delay=0.05)

    def wait_for(self, predicate, timeout=3):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            with self.lock:
                if predicate(list(self.events)):
                    return
            time.sleep(0.02)
        self.fail("event tidak muncul: " + repr(self.events[-5:]))

    def answers(self, events):
        return [e for e in events if e["event"] == "InterviewAnswer" and e.get("done")]

    def test_transcript_then_auto_answer_and_log(self):
        audio = b"".join(tone(20, 0) + tone(40, 6000) + tone(40, 0))
        assistant = self.assistant(audio)
        assistant.start("system", True)
        self.wait_for(lambda ev: self.answers(ev))
        answer = self.answers(self.events)[-1]
        self.assertEqual(answer["text"], "Saya punya 3 tahun pengalaman Laravel.")
        self.assertEqual(answer["question"], "Ceritakan pengalaman Anda?")
        self.assertIn("PROFIL KANDIDAT", self.prompts[0][1]["content"])
        self.assertTrue((Path(self.tmp.name) / "profile.md").is_file())
        log = next((Path(self.tmp.name) / "logs").glob("*.md")).read_text()
        self.assertIn("Ceritakan pengalaman", log)
        self.assertIn("Laravel", log)
        assistant.stop()

    def test_skip_is_not_shown(self):
        self.reply = ["SK", "IP"]
        assistant = self.assistant(b"".join(tone(20, 0) + tone(40, 6000) + tone(40, 0)))
        assistant.start("system", True)
        self.wait_for(lambda ev: self.answers(ev))
        streamed = [e for e in self.events if e["event"] == "InterviewAnswer" and not e.get("done")]
        self.assertEqual(streamed, [])
        self.assertTrue(self.answers(self.events)[-1].get("skipped"))
        assistant.stop()

    def test_manual_answer_without_auto(self):
        assistant = self.assistant(b"".join(tone(20, 0) + tone(40, 6000) + tone(40, 0)))
        assistant.start("mic", False)
        self.wait_for(lambda ev: any(e["event"] == "InterviewTranscript" for e in ev))
        time.sleep(0.15)
        self.assertEqual(self.answers(self.events), [])
        assistant.answer_now()
        self.wait_for(lambda ev: self.answers(ev))
        self.assertIn("jangan balas SKIP", self.prompts[-1][1]["content"])
        assistant.stop()

    def say(self, assistant, text):
        """Transkrip baru seperti dari Whisper, tanpa audio."""
        with assistant.lock:
            assistant.seq += 1
            assistant.transcript.append((assistant.seq, text))
            assistant._schedule_answer()

    def test_ongoing_sound_postpones_but_still_answers(self):
        assistant = self.assistant(b"")
        assistant.start("system", True)
        self.say(assistant, "Tell me about yourself?")
        start = time.monotonic()
        # Suara terus muncul (video, musik, "hmm"): dulu jawaban dibatalkan selamanya.
        while not self.answers(self.events) and time.monotonic() - start < 2:
            assistant._postpone_answer(assistant.session)
            time.sleep(0.01)
        self.assertTrue(self.answers(self.events))
        self.assertLess(time.monotonic() - start, 0.6)
        assistant.stop()

    def test_continued_question_is_merged(self):
        assistant = self.assistant(b"")
        assistant.start("system", True)
        self.say(assistant, "Good morning.")
        self.wait_for(lambda ev: len(self.answers(ev)) == 1)
        self.say(assistant, "Could you tell me about yourself?")
        self.wait_for(lambda ev: len(self.answers(ev)) == 2)
        last = self.answers(self.events)[-1]
        self.assertEqual(last["question"], "Good morning. Could you tell me about yourself?")
        thinking = [e for e in self.events if e["event"] == "InterviewThinking"]
        self.assertEqual(len(thinking), 2)
        assistant.stop()

    def test_capture_ending_reports_error(self):
        assistant = self.assistant(b"", hold=False)
        assistant.start("system", True)
        self.wait_for(lambda ev: any(e["event"] == "InterviewStatus" and e["state"] == "error" for e in ev))

    def test_invalid_source_rejected(self):
        with self.assertRaises(ValueError):
            self.assistant(b"").start("hdmi")

    def test_llm_error_reported(self):
        def broken(messages):
            raise OSError("connection refused")
            yield
        assistant = self.assistant(b"".join(tone(20, 0) + tone(40, 6000) + tone(40, 0)))
        assistant.llm = broken
        assistant.start("system", True)
        self.wait_for(lambda ev: self.answers(ev))
        self.assertIn("LLM gagal", self.answers(self.events)[-1]["error"])
        assistant.stop()


class FallbackTest(unittest.TestCase):
    def test_next_model_used_when_first_fails_before_text(self):
        calls = []
        def fake_chat(config, messages):
            calls.append(config["model"])
            if config["model"] == "fast":
                raise OSError("503")
            yield "ok"
        original = iv.stream_chat
        iv.stream_chat = fake_chat
        try:
            out = "".join(iv.stream_answer({"models": ["fast", "combo"]}, []))
        finally:
            iv.stream_chat = original
        self.assertEqual(out, "ok")
        self.assertEqual(calls, ["fast", "combo"])

    def test_empty_reply_falls_back_and_all_failing_raises(self):
        def fake_chat(config, messages):
            if config["model"] == "empty":
                return
            raise OSError("down")
            yield
        original = iv.stream_chat
        iv.stream_chat = fake_chat
        try:
            with self.assertRaises(OSError):
                "".join(iv.stream_answer({"models": ["empty", "down"]}, []))
        finally:
            iv.stream_chat = original




class HedgeTest(unittest.TestCase):
    def patch_chat(self, behaviours):
        """behaviours: model -> (delay sebelum teks, potongan teks | Exception)."""
        def fake_chat(config, messages, timeout=60):
            delay, result = behaviours[config["model"]]
            time.sleep(delay)
            if isinstance(result, Exception):
                raise result
            yield from result
        original = iv.stream_chat
        iv.stream_chat = fake_chat
        self.addCleanup(setattr, iv, "stream_chat", original)

    def test_slow_primary_loses_to_backup(self):
        self.patch_chat({"fast": (2.0, ["lambat"]), "combo": (0.05, ["cadangan ", "menang"])})
        start = time.monotonic()
        out = "".join(iv.stream_answer({"models": ["fast", "combo"]}, [], hedge_after=0.1))
        self.assertEqual(out, "cadangan menang")
        self.assertLess(time.monotonic() - start, 1.0)

    def test_quick_primary_does_not_start_backup(self):
        calls = []
        def fake_chat(config, messages, timeout=60):
            calls.append(config["model"])
            yield "utama"
        original = iv.stream_chat
        iv.stream_chat = fake_chat
        self.addCleanup(setattr, iv, "stream_chat", original)
        self.assertEqual("".join(iv.stream_answer({"models": ["fast", "combo"]}, [], hedge_after=0.5)), "utama")
        self.assertEqual(calls, ["fast"])

    def test_no_models_raises(self):
        with self.assertRaises(ValueError):
            "".join(iv.stream_answer({"models": []}, []))

    def test_start_runs_warmup_only_for_real_llm(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        warmed = threading.Event()
        t = iv.WhisperTranscriber()
        t.load = lambda: None
        a = iv.InterviewAssistant(lambda e: None, transcriber=t, llm=lambda m: iter(()),
                                  capture=lambda s: FakeProc(b"", False), profile_path=Path(tmp.name) / "p.md",
                                  log_dir=Path(tmp.name) / "logs", warmup=warmed.set)
        a.start("system", True)
        self.assertTrue(warmed.wait(1))
        a.stop()
        self.assertIsNone(iv.InterviewAssistant(lambda e: None, llm=lambda m: iter(())).warmup)

class FakeModel:
    def __init__(self, probs, segments=()):
        self.probs = probs
        self.segments = segments
        self.languages = []

    def detect_language(self, audio):
        return self.probs[0][0], self.probs[0][1], self.probs

    def transcribe(self, audio, language=None, **kwargs):
        self.languages.append(language)
        return iter(self.segments), None


class Seg:
    def __init__(self, text, no_speech_prob, avg_logprob):
        self.text, self.no_speech_prob, self.avg_logprob = text, no_speech_prob, avg_logprob


class LanguageTest(unittest.TestCase):
    def transcriber(self, probs, segments=(), language=""):
        t = iv.WhisperTranscriber(language=language)
        t.model = FakeModel(probs, segments)
        return t

    def test_auto_only_picks_english_or_indonesian(self):
        t = self.transcriber([("la", 0.41), ("en", 0.30), ("id", 0.20)])
        t(b"\0\0" * 1600)
        self.assertEqual(t.model.languages, ["en"])

    def test_locked_language_skips_detection(self):
        t = self.transcriber([("id", 0.96), ("en", 0.02)], language="en")
        t(b"\0\0" * 1600)
        self.assertEqual(t.model.languages, ["en"])

    def test_confident_text_kept_despite_high_no_speech_prob(self):
        t = self.transcriber([("en", 0.9)], [Seg(" Tell me about yourself.", 0.73, -0.3),
                                             Seg(" hmm", 0.9, -1.5)])
        self.assertEqual(t(b"\0\0" * 1600), "Tell me about yourself.")

    def test_start_sets_language_and_rejects_unknown(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        t = iv.WhisperTranscriber()
        a = iv.InterviewAssistant(lambda e: None, transcriber=t, llm=lambda m: iter(()),
                                  capture=lambda s: FakeProc(b"", False), profile_path=Path(tmp.name) / "p.md",
                                  log_dir=Path(tmp.name) / "logs")
        with self.assertRaises(ValueError):
            a.start("system", True, "fr")
        t.load = lambda: None
        a.start("system", True, "en")
        self.assertEqual((a.language, t.language), ("en", "en"))
        a.stop()

if __name__ == "__main__":
    unittest.main()
