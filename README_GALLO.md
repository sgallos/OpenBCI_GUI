# Fork notes: multitaper, state space and eyes experiment widgets

This fork of the OpenBCI GUI (from tag v6.0.0-beta.1) adds three widgets to the widget menu.

| Widget | What it shows |
|---|---|
| Multitaper | Scrolling multitaper spectrogram of one channel (2-s or 1-s windows, 3 tapers, 10 updates per second, 20-s or 60-s view). |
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

## Changes, 28 December 2026

- **Colour scale.** The spectrogram colours are set from the quiet columns only. A column whose middle value sits more than 6 dB above the usual column is treated as a noise burst and left out, and the range moves a little each frame, so a burst of very high power no longer squashes the picture.
- **Multitaper.** 10 updates per second (was 4), a 20-s view by default with 60 s as an option, and a 1-s window option that reacts twice as fast at 3 Hz resolution. One update of all 8 channels takes about 1 ms.
- **State space model, own peak.** Calibration first finds the person's own peak between 7.5 and 13.5 Hz and fits the model in a band 1.5 Hz either side of it. The unsupervised fit sorts windows by band power relative to the neighbouring frequencies, so a window that is loud everywhere is not mistaken for the rhythm. `SSModel.ratioInit = false` restores the V6 MATLAB rule, which `tests_ss/TestSS.java` uses.
- Checked offline on the 25 December recordings (7 files, replayed through `SSModel.java` the way the engine calls it). Not yet looked at on screen in the GUI.

## Subjects and organized saving, 28 December 2026

The Eyes Experiment widget has a Subject box. Type a name, or press "Next subject" to step through the subjects already on file. Every full run, practice run and free recording is saved in its own folder:

`Documents/OpenBCI_GUI/Subjects/<Subject>/<Subject>_<date>_<time>_<task>/`

- `data.csv`: every sample of the run (time, sample number, raw channels in uV, cue: 0 none, 1 eyes closed, 2 eyes open)
- `cues.csv`: time-stamped events
- `info.txt`: subject, task, length, channels used, model status, result

`Subjects/index.csv` lists every run of every subject, one line each. "Free recording" records with no cues until Stop is pressed. Built and compiled, not yet tried on screen.

## Experiment menu, 29 December 2026

The Eyes Experiment widget has an Experiment menu: Standard (2 min calibration, 10 rounds of 20 s), Long blocks (2 min calibration, 6 rounds of 40 s) and Baseline (2 min open, 2 min closed, no model). While idle the panel shows the plan and the instructions for the chosen experiment. Each run records its plan in `cues.csv` and whether it was COMPLETED as planned or STOPPED EARLY in `info.txt` and `Subjects/index.csv`. The channel scan now warns when all channels read the same signal. Built, not yet tried on screen.
