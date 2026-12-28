////////////////////////////////////////////////////////////////////////////////////////////
//
//    W_StateSpace.pde
//
//    Three widgets added in this fork. The numbers come from SS_Engine.pde and SSModel.java.
//      Multitaper Spectrogram    plain multitaper (2-s or 1-s windows, 3 tapers, 10 updates per second), one channel
//      State Space Spectrogram   the calibrated state space multitaper model, with channel scan and P(on)
//      Eyes Experiment           cued eyes open / eyes closed run: beeps, markers, calibration and a score
//
//    Sebastian Gallo, December 2026
//
////////////////////////////////////////////////////////////////////////////////////////////

W_MTSpectrogram w_mtSpectrogram;
W_StateSpace w_stateSpace;
W_EyesExperiment w_eyesExperiment;
EyesRun eyesRun;

boolean ssMenusClosed() { return !topNav.configSelector.isVisible && !topNav.layoutSelector.isVisible; }

// ======================================= Multitaper Spectrogram =======================================

class W_MTSpectrogram extends Widget {
    int chan = 0; float fMax = 30, span = 20; PImage img; float[] range = {-10, 20, 0};

    W_MTSpectrogram(PApplet _parent) {
        super(_parent);
        List<String> ch = new ArrayList<String>(); for (int i = 0; i < nchan; i++) ch.add("Ch " + (i + 1));
        addDropdown("MTSpecChannel", "Channel", ch, 0);
        addDropdown("MTSpecMaxFreq", "Max Freq", Arrays.asList("30 Hz", "45 Hz"), 0);
        addDropdown("MTSpecWindow", "Window", Arrays.asList("2 s", "1 s fast"), 0);
        addDropdown("MTSpecSpan", "Time", Arrays.asList("20 s", "60 s"), 0);
        img = createImage(ssEngine.DHIST, 180, RGB);
    }

    public void draw() {
        super.draw();
        SSEngine e = ssEngine;
        ssDrawSpectrogram(img, e.mtHist[chan], e.mtD.f, fMax, e.dTicks, range, round(span * 10), span, x, y, w, h,
            "Multitaper, channel " + (chan + 1) + " (" + (e.dWin >= 2 ? "2-s windows, 2 Hz" : "1-s windows, 3 Hz") + ", 10 updates/s, " + nf((float) e.mtMs, 0, 1) + " ms each)");
    }
}

void MTSpecChannel(int n) { w_mtSpectrogram.chan = n; w_mtSpectrogram.range[2] = 0; }
void MTSpecMaxFreq(int n) { w_mtSpectrogram.fMax = n == 0 ? 30 : 45; w_mtSpectrogram.range[2] = 0; }
void MTSpecWindow(int n) { ssEngine.configureDisplay(n == 0 ? 2 : 1); w_mtSpectrogram.range[2] = 0; }
void MTSpecSpan(int n) { w_mtSpectrogram.span = n == 0 ? 20 : 60; w_mtSpectrogram.range[2] = 0; }

// ======================================= State Space Spectrogram =======================================

class W_StateSpace extends Widget {
    ControlP5 localCP5; Button calButton, scanButton;
    PImage img; float[] range = {-10, 20, 0}; int calSeconds = 120; float span = 20;

    W_StateSpace(PApplet _parent) {
        super(_parent);
        addDropdown("SSCalLength", "Calibrate", Arrays.asList("1 min", "2 min", "5 min"), 1);
        addDropdown("SSWindowLength", "Window", Arrays.asList("2 s", "1 s"), 0);
        addDropdown("SSTimeSpan", "Time", Arrays.asList("20 s", "60 s"), 0);
        img = createImage(ssEngine.HIST, 165, RGB);
        localCP5 = new ControlP5(ourApplet); localCP5.setGraphics(ourApplet, 0, 0); localCP5.setAutoDraw(false);
        calButton = createButton(localCP5, "ssCalButton", "Calibrate", x + 6, y + 4, 110, 22, p5, 12, colorNotPressed, OPENBCI_DARKBLUE);
        calButton.setBorderColor(OBJECT_BORDER_GREY);
        calButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) {
            if (!ssMenusClosed()) return;
            if (ssEngine.calibrating) ssEngine.cancelCalibration(); else ssEngine.startCalibration(calSeconds, false);
        } });
        calButton.setDescription("Scans the channels, records a calibration, then fits the model. Alternate about 20 s eyes open and 20 s eyes closed while it records.");
        scanButton = createButton(localCP5, "ssScanButton", "Rescan channels", x + 122, y + 4, 130, 22, p5, 12, colorNotPressed, OPENBCI_DARKBLUE);
        scanButton.setBorderColor(OBJECT_BORDER_GREY);
        scanButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed()) ssEngine.scan(); } });
        scanButton.setDescription("Checks which channels are giving usable signal. The model uses only those, from the next calibration on.");
    }

    public void draw() {
        super.draw();
        SSEngine e = ssEngine;
        calButton.getCaptionLabel().setText(e.calibrating ? "Stop" : "Calibrate");
        pushStyle();
        fill(OPENBCI_DARKBLUE); textFont(p5, 12); textAlign(LEFT, TOP);
        text(e.status, x + 262, y + 2);
        text(e.scanText, x + 262, y + 17);
        int top = y + 34;
        if (e.calibrating || e.fitting) {
            noFill(); stroke(OPENBCI_DARKBLUE); rect(x + 8, top, w - 16, 10);
            noStroke(); fill(buttonsLightBlue); rect(x + 8, top, (w - 16) * (e.fitting ? 1 : e.calProgress()), 10);
        }
        SSModel m = e.model;
        if (m == null || e.ssHist == null) {
            fill(OPENBCI_DARKBLUE); textFont(p4, 14); textAlign(CENTER, CENTER);
            String msg = e.calibrating ? "Recording calibration.\nAlternate about 20 s eyes open\nand 20 s eyes closed."
                       : e.fitting ? "Fitting the model..."
                       : "Start the data stream, then press Calibrate.\nIt scans the channels, records a calibration\nand fits the model. Or run the Eyes Experiment\nwidget, which calibrates with cues.";
            text(msg, x + w / 2, y + 40 + (h - 50) / 2);
        } else {
            int strip = 58, sh = h - 46 - strip;
            ssDrawSpectrogram(img, e.ssHist, m.f, 30, e.ticks, range, round(span * 4), span, x, top + 10, w, sh, "State space model, channel " + (e.used[e.dsp] + 1) + ", band " + nf(e.bandLo, 0, 1) + " to " + nf(e.bandHi, 0, 1) + " Hz" + (e.lastBad ? "   (noisy window, holding)" : ""));
            int ax = x + 46, aw = w - 46 - 64, ay = top + 10 + sh + 2, ah = strip - 18, hl = e.HIST, cols = round(span * 4);
            if (aw > 20) {
                noStroke();
                for (int c = 0; c < cols; c++) {
                    int k = e.ticks - cols + c; if (k < 0) continue; int src = k % hl;
                    if (e.onHist[src]) { fill(57, 128, 204, 60); rect(ax + c * aw / (float) cols, ay, aw / (float) cols + 1, ah); }
                }
                noFill(); stroke(OPENBCI_DARKBLUE); rect(ax, ay, aw, ah);
                stroke(31, 69, 110); strokeWeight(2); noFill(); beginShape();
                for (int c = 0; c < cols; c++) {
                    int k = e.ticks - cols + c; if (k < 0) continue; float v = e.pOnHist[k % hl]; if (Float.isNaN(v)) continue;
                    vertex(ax + (c + .5) * aw / (float) cols, ay + ah - v * ah);
                }
                endShape(); strokeWeight(1);
                fill(OPENBCI_DARKBLUE); textFont(p5, 12); textAlign(RIGHT, CENTER); text("P(on)", ax - 6, ay + ah / 2);
                textAlign(LEFT, CENTER);
                String rd = m.on ? "ON" : "off";
                if (!Double.isNaN(e.alphaDb)) rd += "  " + nf((float) e.alphaDb, 0, 1) + " dB";
                text(rd, ax + aw + 8, ay + ah / 2 - 8);
                if (!Double.isNaN(e.alphaDb)) text("[" + nf((float) e.alphaLoDb, 0, 1) + ", " + nf((float) e.alphaHiDb, 0, 1) + "]", ax + aw + 8, ay + ah / 2 + 8);
            }
        }
        popStyle();
        localCP5.draw();
    }

    public void screenResized() {
        super.screenResized();
        localCP5.setGraphics(ourApplet, 0, 0);
        calButton.setPosition(x + 6, y + 4); scanButton.setPosition(x + 122, y + 4);
    }
}

void SSTimeSpan(int n) { w_stateSpace.span = n == 0 ? 20 : 60; w_stateSpace.range[2] = 0; }
void SSCalLength(int n) { w_stateSpace.calSeconds = n == 0 ? 60 : n == 1 ? 120 : 300; }
void SSWindowLength(int n) { ssEngine.win = n == 0 ? 2 : 1; ssEngine.status = "Window set to " + (n == 0 ? "2 s" : "1 s") + ". It applies at the next calibration."; }

// ======================================= Eyes Experiment =======================================

// The run itself. Lives outside the widget so it keeps going when the widget is not on screen.
class EyesRun {
    final int M_CLOSED = 1, M_OPEN = 2, M_START = 3, M_END = 4;      // marker values written into the recording
    class Phase { String name; int kind; float dur, start; Phase(String n, int k, float d) { name = n; kind = k; dur = d; } }   // kind: 0 ready, 1 closed, 2 open
    ArrayList<Phase> plan = new ArrayList<Phase>();
    boolean running = false, full = false; int idx = -1; long t0; float total = 0;
    String message = "Start the data stream, then start a run.", result = "";
    PrintWriter log; String logPath = "";
    // scoring, test rounds only
    int lastTick = 0, nTot = 0, nRight = 0, nSwitch = 0, nCaught = 0; float sumDelay = 0; boolean waiting = false; long switchMs;
    double sumC = 0, sumO = 0; int nC = 0, nO = 0;

    void start(boolean _full) {
        if (running) return;
        if (!currentBoard.isStreaming()) { message = "Start the data stream first."; return; }
        if (ssEngine.seen < 5 * ssEngine.fs) { message = "Wait 5 s after starting the stream, then try again."; return; }
        full = _full; plan.clear();
        plan.add(new Phase("Get ready. Eyes open, look at your spot.", 0, 5));
        if (full) {
            plan.add(new Phase("Calibration, eyes open", 2, 60)); plan.add(new Phase("Calibration, eyes closed", 1, 60));
            for (int i = 1; i <= 10; i++) { plan.add(new Phase("Round " + i + " of 10, eyes open", 2, 20)); plan.add(new Phase("Round " + i + " of 10, eyes closed", 1, 20)); }
        } else {
            for (int i = 1; i <= 2; i++) { plan.add(new Phase("Practice " + i + " of 2, eyes open", 2, 10)); plan.add(new Phase("Practice " + i + " of 2, eyes closed", 1, 10)); }
        }
        total = 0; for (Phase p : plan) { p.start = total; total += p.dur; }
        nTot = 0; nRight = 0; nSwitch = 0; nCaught = 0; sumDelay = 0; waiting = false; sumC = 0; sumO = 0; nC = 0; nO = 0; result = "";
        try {
            String dir = settings.getSessionPath(); if (dir == null || dir.equals("")) dir = directoryManager.getRecordingsPath();
            File f = new File(dir, "EyesExperiment_" + directoryManager.getFileNameDateTime() + ".csv"); f.getParentFile().mkdirs();
            log = new PrintWriter(new java.io.FileWriter(f)); logPath = f.getAbsolutePath();
            log.println("unix_ms,event,detail");
        } catch (Exception e) { log = null; logPath = ""; println("EyesRun: could not open the cue log: " + e); }
        idx = -1; t0 = System.currentTimeMillis(); running = true; lastTick = ssEngine.ticks; message = "";
        event("START", full ? "full run" : "practice"); marker(M_START);
    }

    void event(String ev, String detail) { if (log != null) { log.println(System.currentTimeMillis() + "," + ev + "," + detail); log.flush(); } println("EyesRun " + ev + " " + detail); }

    void marker(int v) {
        if (currentBoard instanceof BoardBrainFlow && ((DataSource) currentBoard).getMarkerChannel() != -1) ((Board) currentBoard).insertMarker(v);
    }

    float elapsed() { return (System.currentTimeMillis() - t0) / 1000.0; }
    Phase phase() { return idx >= 0 && idx < plan.size() ? plan.get(idx) : null; }
    boolean inTest() { return full && idx >= 3; }

    void update() {
        if (!running) return;
        if (!currentBoard.isStreaming()) { stop("The data stream stopped."); return; }
        float e = elapsed();
        if (e >= total) { finish(); return; }
        int i = max(idx, 0); while (i < plan.size() - 1 && e >= plan.get(i).start + plan.get(i).dur) i++;
        if (i != idx) {
            idx = i; Phase p = plan.get(i);
            if (p.kind == 1) { ssBeep(new float[] {330}, new float[] {.6}); marker(M_CLOSED); event("CLOSE", p.name); }
            if (p.kind == 2) { ssBeep(new float[] {880, 0, 880}, new float[] {.15, .1, .15}); marker(M_OPEN); event("OPEN", p.name); }
            ssEngine.cue = p.kind == 1;
            if (full && i == 1) { if (!ssEngine.startCalibration(120, true)) { stop("Calibration could not start. " + ssEngine.status); return; } }
            if (inTest()) { nSwitch++; waiting = true; switchMs = System.currentTimeMillis(); }
        }
        if (inTest() && ssEngine.ticks != lastTick) {
            SSModel m = ssEngine.model; boolean closed = plan.get(idx).kind == 1; float into = e - plan.get(idx).start;
            if (m != null && !ssEngine.fitting) {
                nTot++; if (m.on == closed) nRight++;
                if (waiting && m.on == closed) { waiting = false; nCaught++; sumDelay += (System.currentTimeMillis() - switchMs) / 1000.0; }
                event("TICK", (closed ? "closed" : "open") + "," + nf((float) m.pOn, 0, 3) + "," + (m.on ? 1 : 0) + "," + nf((float) ssEngine.alphaDb, 0, 2) + "," + nf((float) ssEngine.mtAlphaDb, 0, 2));
            }
            if (into > 3 && !Double.isNaN(ssEngine.mtAlphaDb)) { if (closed) { sumC += ssEngine.mtAlphaDb; nC++; } else { sumO += ssEngine.mtAlphaDb; nO++; } }
        }
        lastTick = ssEngine.ticks;
    }

    void finish() {
        running = false; ssEngine.cue = false; idx = -1;
        ssBeep(new float[] {660, 0, 660, 0, 660}, new float[] {.2, .1, .2, .1, .2}); marker(M_END);
        if (full) {
            result = "Alpha power (8 to 13 Hz, plain multitaper): closed " + (nC > 0 ? nf((float) (sumC / nC), 0, 1) : "?") + " dB, open " + (nO > 0 ? nf((float) (sumO / nO), 0, 1) : "?") + " dB"
                   + (nC > 0 && nO > 0 ? ", difference " + nf((float) (sumC / nC - sumO / nO), 0, 1) + " dB." : ".")
                   + "\nModel: right state " + (nTot > 0 ? nf(100.0 * nRight / nTot, 0, 0) + "% of the time" : "not scored")
                   + ", followed " + nCaught + " of " + nSwitch + " switches" + (nCaught > 0 ? ", average delay " + nf(sumDelay / nCaught, 0, 1) + " s." : ".");
        } else result = "Practice finished.";
        event("END", result.replace("\n", " | ").replace(",", ";"));
        if (log != null) { log.close(); log = null; }
        message = "Finished." + (logPath.equals("") ? "" : "\nCue log saved in the session folder:\n" + new File(logPath).getName());
    }

    void stop(String why) {
        if (!running) return;
        running = false; ssEngine.cue = false; idx = -1; ssEngine.cancelCalibration();
        event("STOP", why); if (log != null) { log.close(); log = null; }
        message = why;
    }
}

class W_EyesExperiment extends Widget {
    ControlP5 localCP5; Button fullButton, practiceButton, stopButton;

    W_EyesExperiment(PApplet _parent) {
        super(_parent);
        localCP5 = new ControlP5(ourApplet); localCP5.setGraphics(ourApplet, 0, 0); localCP5.setAutoDraw(false);
        fullButton = mk("eyesFullButton", "Start full run (8 min 45 s)", 190, "Calibration (1 min open, 1 min closed), then 10 rounds of 20 s open and 20 s closed. Beeps cue every switch.");
        fullButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed()) eyesRun.start(true); } });
        practiceButton = mk("eyesPracticeButton", "Practice (45 s)", 120, "Two short rounds to learn the beeps. Nothing is calibrated or scored.");
        practiceButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed()) eyesRun.start(false); } });
        stopButton = mk("eyesStopButton", "Stop", 70, "Stops the run.");
        stopButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed()) eyesRun.stop("Stopped."); } });
    }

    Button mk(String id, String label, int bw, String help) {
        Button b = createButton(localCP5, id, label, x, y, bw, 24, p5, 12, colorNotPressed, OPENBCI_DARKBLUE);
        b.setBorderColor(OBJECT_BORDER_GREY); b.setDescription(help); return b;
    }

    public void draw() {
        super.draw();
        EyesRun r = eyesRun; SSEngine e = ssEngine;
        pushStyle();
        int px = x + 8, py = y + 36, pw = w - 16, ph = max(60, h - 36 - 112);
        EyesRun.Phase p = r.phase();
        color bg = color(235); color fg = OPENBCI_DARKBLUE; String big = "Ready", sub = r.message; String count = "";
        if (r.running && p != null) {
            float left = p.start + p.dur - r.elapsed();
            if (p.kind == 1) { bg = color(31, 47, 74); fg = WHITE; big = "Eyes closed"; }
            else if (p.kind == 2) { bg = color(37, 125, 224); fg = WHITE; big = "Eyes open"; }
            else big = "Get ready";
            sub = p.name; count = nf((int) ceil(max(left, 0)) / 60, 1) + ":" + nf((int) ceil(max(left, 0)) % 60, 2);
        }
        noStroke(); fill(bg); rect(px, py, pw, ph, 6);
        fill(fg); textAlign(CENTER, CENTER);
        textFont(h2, 20); text(big, px + pw / 2, py + ph * .22);
        if (!count.equals("")) { textFont(h1, 32); text(count, px + pw / 2, py + ph * .52); }
        textFont(p4, 14); text(sub, px + pw / 2, py + ph * (count.equals("") ? .5 : .8));
        if (r.running) { noStroke(); fill(200); rect(px, py + ph + 4, pw, 5); fill(buttonsLightBlue); rect(px, py + ph + 4, pw * constrain(r.elapsed() / r.total, 0, 1), 5); }
        fill(OPENBCI_DARKBLUE); textFont(p5, 12); textAlign(LEFT, TOP);
        int ty = py + ph + 14;
        String live = e.status;
        if (e.model != null && !e.fitting) live = "Model: " + (e.model.on ? "alpha ON" : "alpha off") + ", P(on) " + nf((float) e.model.pOn, 0, 2) + (Double.isNaN(e.alphaDb) ? "" : ", " + nf((float) e.alphaDb, 0, 1) + " dB") + "     " + e.scanText;
        text(live, px, ty);
        text("One long low beep: close your eyes.   Two short high beeps: open them.", px, ty + 16);
        text("Three beeps: finished.   Markers in the recording: 1 closed, 2 open, 3 start, 4 end.", px, ty + 32);
        if (!r.result.equals("")) text(r.result, px, ty + 50);
        popStyle();
        fullButton.setLock(r.running); practiceButton.setLock(r.running);
        localCP5.draw();
    }

    public void screenResized() {
        super.screenResized();
        localCP5.setGraphics(ourApplet, 0, 0);
        fullButton.setPosition(x + 8, y + 6); practiceButton.setPosition(x + 204, y + 6); stopButton.setPosition(x + 330, y + 6);
    }
}
