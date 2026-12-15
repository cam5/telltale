"""THROWAWAY (TEL-2). Mirrors recorder.py record_audio: sounddevice InputStream 16 kHz mono; count frames vs perf_counter.
usage: python oa_audio.py <seconds>"""
import sys, time, json, sounddevice as sd
frames = 0
def cb(indata, n, t, status):
    global frames; frames += n
s = sd.InputStream(callback=cb, samplerate=16000, channels=1)
t0 = time.perf_counter(); s.start(); time.sleep(float(sys.argv[1])); s.stop(); s.close(); el = time.perf_counter() - t0
print(json.dumps({"rate": s.samplerate, "frames": frames, "elapsed_s": el, "samples_s": frames / s.samplerate,
                  "drift_ms_vs_elapsed": (frames / s.samplerate - el) * 1000}))
