# Measuring speaker leakage

This local experiment estimates how strongly steady playback from the selected process appears in the microphone channel. Run it separately for each speaker or headphone configuration. Use a controlled test with a steady, comfortable-level broadband noise signal, a quiet room, and a fixed microphone position, gain and output volume. Record those settings with the result. Use the app's ordinary consent and diagnostic-save controls.

1. Start capture with the remote source quiet. Leave enough baseline for a five-second microphone reading.
2. Play the steady stimulus through the selected process for at least ten seconds. Keep local speakers silent apart from the stimulus. Stop capture and reveal its directory.
3. Choose five seconds from the middle of playback in each WAV. Choose a separate five seconds in the quiet microphone baseline. The two files have independent origins. Each start below is measured from the start of its own file. Use the waveform or the packet rows in `events.json` to select the intervals. For each stream, `wavFrameOffset / 16000` gives an offset in its WAV and `host` anchors the packet on the session clock. Avoid silence transitions, pauses, device switches, packet gaps and format changes.
4. Substitute the session path and your measured offsets into this example. Use the same duration for all three windows.

```sh
python3 Scripts/measure-leakage.py measure "/path/to/session" \
  --system-start 12.1 --mic-start 12.4 --quiet-start 2 --seconds 5
```

The script reads bounded chunks of local PCM16, removes each window's DC component, and reports AC RMS dBFS for the selected process, microphone and quiet baseline. It estimates the leakage ratio in dB as `10 × log10((microphone power − baseline power) / system power)`. A result of −20 dB means the estimated playback component in the microphone has one tenth the RMS amplitude of the digital system reference. The raw microphone-to-system ratio remains available for comparison.

A silent system reference produces an error. A microphone window at or below measured background yields a null corrected estimate. Full-scale samples invalidate the corrected estimate and call for a repeat at lower gain. Near the noise floor, small changes in background can dominate the result. Any local voice, time-varying ambient noise, automatic gain change, or nonlinear processing can bias the estimate. Independent time windows accommodate startup offsets for steady signals. This procedure cannot identify individual speakers, quantify acoustic SPL, or measure echo delay.

Run the deterministic check with `python3 Scripts/measure-leakage.py self-test`. It passed with different stream offsets, a known −20 dB gain, orthogonal background noise and DC, silent channels, clipping, overlapping windows and an out-of-bounds selection. The test creates temporary WAV fixtures and removes them on exit. Speaker and headphone measurements on physical devices remain **NOT RUN**.
