# Fork notes: multitaper, state space and eyes experiment widgets

This fork of the OpenBCI GUI (from tag v6.0.0-beta.1) adds three widgets to the widget menu.

| Widget | What it shows |
|---|---|
| Multitaper | Scrolling multitaper spectrogram of one channel (2-s windows, 3 tapers, 4 updates per second). |
| State Space | The calibrated real-time state space multitaper model: its spectrogram, the probability that the band is in its high state, and a 95% band on the estimate. |
| Eyes Experiment | A cued eyes open / eyes closed run: beeps, markers in the recording, a cued calibration, then 10 test rounds and a score. |

## How they work
- `OpenBCI_GUI/SSModel.java`: the model, in plain Java. Ported from the MATLAB reference (`fit_v6.m`, `rt_step_v6.m`).
- `OpenBCI_GUI/SS_Engine.pde`: runs every frame from `DataProcessing.process()`. Counts new samples, computes the multitaper spectrum,
  scans the channels, records calibrations, fits the model in a background thread and steps it 4 times per second.
- `OpenBCI_GUI/W_StateSpace.pde`: the three widgets and the experiment run.
- Changes to existing files: three widgets registered in `WidgetManager.pde`, one line added to `DataProcessing.pde`.

## Channel scan
Before every calibration the engine checks each channel over the last 5 s and uses only the good ones. A channel is dropped if it is
switched off, railed, mostly mains noise (more than 80% of its power at 50 or 60 Hz), flat (under 0.3 uV rms) or too large (over 150 uV rms).
The thresholds come from two recordings where all eight channels were good. They have not been checked against a deliberately unplugged lead.

## Eyes experiment
Full run, 8 min 45 s: 5 s ready, 60 s eyes open, 60 s eyes closed (cued calibration), then 10 rounds of 20 s open and 20 s closed.
One long low beep means close, two short high beeps mean open, three beeps mean finished.
Markers written into the recording: 1 closed, 2 open, 3 run start, 4 run end.
A cue log (`EyesExperiment_<date>.csv`, with one line per cue and per model update) is saved in the session folder.

## Build
1. Install Processing 4 and copy `OpenBCI_GUI/libraries/*` to `~/Documents/Processing/libraries/`.
2. Run `./build_gallo_app.sh`. It builds the sketch and makes `dist/OpenBCI_GUI_Gallo.app`, a copy of the installed
   OpenBCI GUI v6.0.0-beta.1 with the new code. The installed app is not changed.

## Tests
`tests_ss/TestSS.java` checks the Java model against reference output from the MATLAB version (`tests_ss/eqjava.m` writes it).
Result on 25 Dec 2026, five cases (1, 2 and 8 channels, 1-s and 2-s windows, cued and uncued fits): on/off state identical in every step,
P(on) within 3e-7, power within 2e-7 and band limits within 1.2e-5 (relative).

## Credit and AI use
The model is Sebastian Gallo's. The shared discrete state follows Garwood et al. 2021 (PLOS Comput Biol 17:e1009280).
The code in this fork was written with the help of Claude (Anthropic) under Sebastian's direction, and checked against his MATLAB reference.
The OpenBCI GUI itself is by OpenBCI and its contributors (MIT license).
