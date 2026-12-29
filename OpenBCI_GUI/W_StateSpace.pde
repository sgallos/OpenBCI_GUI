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
        calButton.setDescription("Scans the channels, records a calibration, then fits the model. Start with eyes open and alternate 30 s open, 30 s closed while it records.");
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
            String msg = e.calibrating ? "Recording calibration.\nStart with eyes open, then alternate\n30 s eyes open and 30 s eyes closed."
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
void EyesProtocol(int n) { if (!eyesRun.running) eyesRun.protocol = n; }
void SSCalLength(int n) { w_stateSpace.calSeconds = n == 0 ? 60 : n == 1 ? 120 : 300; }
void SSWindowLength(int n) { ssEngine.win = n == 0 ? 2 : 1; ssEngine.status = "Window set to " + (n == 0 ? "2 s" : "1 s") + ". It applies at the next calibration."; }

// ======================================= Subjects and organized saving =======================================

// Every run is saved in its own folder:  <GUI data folder>/Subjects/<Subject>/<Subject>_<date>_<time>_<task>/
//   data.csv   every sample of the run: time, sample number, the raw channels in uV, and the cue (0 none, 1 eyes closed, 2 eyes open)
//   cues.csv   time-stamped events (the cue log)
//   info.txt   subject, task, length, channels used, model status, result, and where the GUI's own full recording is
// Subjects/index.csv gets one line per run, so every run of every subject is listed in one place.
SubjectRecorder subjectRec;

class SubjectRecorder {
    String subject = "Subject1", task = "", folder = "", lastSaved = "";
    File dir; PrintWriter data, cues; boolean on = false; long t0, rows = 0;

    SubjectRecorder() {
        try { String[] s = loadStrings(root() + "last_subject.txt"); if (s != null && s.length > 0 && clean(s[0]).length() > 0) subject = clean(s[0]); } catch (Exception e) { }
    }

    String root() { return directoryManager.getGuiDataPath() + "Subjects" + File.separator; }

    String clean(String s) { return s == null ? "" : s.trim().replaceAll("\\s+", "_").replaceAll("[^A-Za-z0-9_\\-]", ""); }

    void setSubject(String s) {
        s = clean(s); if (s.length() == 0 || on) return;
        subject = s;
        try { new File(root()).mkdirs(); saveStrings(root() + "last_subject.txt", new String[] {subject}); } catch (Exception e) { }
    }

    String[] known() {
        File[] fs = new File(root()).listFiles(); ArrayList<String> out = new ArrayList<String>();
        if (fs != null) for (File f : fs) if (f.isDirectory()) out.add(f.getName());
        java.util.Collections.sort(out); return out.toArray(new String[0]);
    }

    int runsOf(String s) { File[] fs = new File(root() + s).listFiles(); int n = 0; if (fs != null) for (File f : fs) if (f.isDirectory()) n++; return n; }

    void nextSubject() {
        String[] k = known(); if (k.length == 0 || on) return;
        int i = java.util.Arrays.asList(k).indexOf(subject); setSubject(k[(i + 1) % k.length]);
    }

    boolean start(String _task) {
        if (on) return false;
        try {
            task = _task; folder = subject + "_" + directoryManager.getFileNameDateTime() + "_" + task;
            dir = new File(root() + subject, folder); dir.mkdirs();
            data = new PrintWriter(new java.io.BufferedWriter(new java.io.FileWriter(new File(dir, "data.csv")), 1 << 16));
            StringBuilder h = new StringBuilder("unix_time_s,sample_index");
            for (int c = 0; c < nchan; c++) h.append(",ch").append(c + 1).append("_uV");
            data.println(h.append(",cue").toString());
            cues = new PrintWriter(new java.io.FileWriter(new File(dir, "cues.csv"))); cues.println("unix_ms,event,detail");
            t0 = System.currentTimeMillis(); rows = 0; on = true;
            setSubjectFile();
            return true;
        } catch (Exception e) { println("SubjectRecorder: could not start: " + e); close(); return false; }
    }

    void setSubjectFile() { try { saveStrings(root() + "last_subject.txt", new String[] {subject}); } catch (Exception e) { } }

    // the newest n samples, straight from the board (raw, unfiltered)
    void samples(int n, int cue) {
        if (!on || n <= 0) return;
        try {
            List<double[]> d = currentBoard.getData(n); int[] ex = currentBoard.getEXGChannels(); int ts = currentBoard.getTimestampChannel(), si = currentBoard.getSampleIndexChannel();
            StringBuilder sb = new StringBuilder();
            for (double[] r : d) {
                sb.setLength(0); sb.append(String.format(java.util.Locale.US, "%.4f,%d", r[ts], (int) r[si]));
                for (int c = 0; c < ex.length; c++) sb.append(String.format(java.util.Locale.US, ",%.3f", r[ex[c]]));
                data.println(sb.append(',').append(cue).toString()); rows++;
            }
        } catch (Exception e) { println("SubjectRecorder: write failed: " + e); }
    }

    void event(String ev, String detail) { if (on && cues != null) { cues.println(System.currentTimeMillis() + "," + ev + "," + detail); cues.flush(); } }

    void close() { if (data != null) data.close(); if (cues != null) cues.close(); data = null; cues = null; on = false; }

    void stop(String result) {
        if (!on) return;
        float secs = (System.currentTimeMillis() - t0) / 1000.0; String res = result == null ? "" : result.replace("\n", " | ");
        close();
        try {
            String sess = settings.getSessionPath();
            saveStrings(new File(dir, "info.txt").getAbsolutePath(), new String[] {
                "Subject: " + subject, "Task: " + task, "Started: " + new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new java.util.Date(t0)),
                "Length: " + nf(secs, 0, 1) + " s, " + rows + " samples at " + currentBoard.getSampleRate() + " Hz, " + nchan + " channels",
                "Channel scan: " + ssEngine.scanText, "Model: " + ssEngine.status, "Result: " + res,
                "Cue column in data.csv: 0 none, 1 eyes closed, 2 eyes open. Channel values are raw, in uV.",
                "Full OpenBCI recording of the session (if the GUI was recording): " + (sess == null ? "" : sess) });
            File ix = new File(root() + "index.csv"); boolean fresh = !ix.exists();
            PrintWriter p = new PrintWriter(new java.io.FileWriter(ix, true));
            if (fresh) p.println("subject,task,started,length_s,samples,folder,result");
            p.println(subject + "," + task + "," + new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new java.util.Date(t0)) + "," + nf(secs, 0, 1).replace(",", "") + "," + rows + "," + folder + "," + res.replace(",", ";"));
            p.close();
        } catch (Exception e) { println("SubjectRecorder: could not write info: " + e); }
        lastSaved = "Subjects/" + subject + "/" + folder;
        println("SubjectRecorder saved " + dir.getAbsolutePath());
    }
}

// ======================================= Eyes Experiment =======================================

// The run itself. Lives outside the widget so it keeps going when the widget is not on screen.
class EyesRun {
    final int M_CLOSED = 1, M_OPEN = 2, M_START = 3, M_END = 4;      // marker values written into the recording
    class Phase { String name; int kind; float dur, start; boolean test = false; Phase(String n, int k, float d) { name = n; kind = k; dur = d; } }   // kind: 0 ready, 1 closed, 2 open. test: scored
    ArrayList<Phase> plan = new ArrayList<Phase>();
    boolean running = false, full = false; int idx = -1; long t0; float total = 0;
    String message = "Start the data stream, then start a run.", result = "";
    // The experiments. Each has a name, a short tag for the folder name, whether it calibrates the model, and the instructions shown before it starts.
    int protocol = 0; boolean hasCal = false;
    final String[] protoName = {"Eyes open / closed, standard", "Eyes open / closed, long blocks", "Resting baseline"};
    final String[] protoTag = {"eyes", "eyes_long", "baseline"};
    final String[] protoLen = {"8 min 45 s", "10 min 5 s", "4 min 5 s"};
    final String[][] protoHelp = {
        { "Plan: 2 min calibration (30 s open, 30 s closed, twice), then 10 rounds of 20 s open and 20 s closed.",
          "The model is fitted after calibration and scored on the 10 rounds." },
        { "Plan: 2 min calibration (30 s open, 30 s closed, twice), then 6 rounds of 40 s open and 40 s closed.",
          "Use this when alpha takes a while to appear after the eyes close." },
        { "Plan: 2 min eyes open, then 2 min eyes closed. One switch only.",
          "No model and no scoring. A clean comparison of the two states." } };
    final String[] protoCommon = {
        "Before: type the subject name, start the stream, wait for the channel check below to read well.",
        "Sit still, jaw loose, no talking. Eyes open means looking at one spot at eye level.",
        "One long low beep: close your eyes. Two short high beeps: open them. Three beeps: finished.",
        "If anything goes wrong, press Stop and start the run again. A stopped run is marked as stopped." };
    Phase tst(Phase p) { p.test = true; return p; }
    // scoring, test rounds only
    int lastTick = 0, nTot = 0, nRight = 0, nSwitch = 0, nCaught = 0; float sumDelay = 0; boolean waiting = false; long switchMs;
    double sumC = 0, sumO = 0; int nC = 0, nO = 0;

    void start(boolean _full) {
        if (running) return;
        if (!currentBoard.isStreaming()) { message = "Start the data stream first."; return; }
        if (ssEngine.seen < 5 * ssEngine.fs) { message = "Wait 5 s after starting the stream, then try again."; return; }
        full = _full; plan.clear();
        plan.add(new Phase("Get ready. Eyes open, look at your spot.", 0, 5));
        hasCal = full && protocol != 2;
        if (full && protocol == 2) {
            plan.add(tst(new Phase("Eyes open", 2, 120))); plan.add(tst(new Phase("Eyes closed", 1, 120)));
        } else if (full) {
            // calibration: open, closed, open, closed, 30 s each. Starting open gives a resting baseline first, two blocks of each state
            // keep a slow drift from looking like an eye effect, and 30 s leaves time for alpha that builds slowly after the eyes close.
            for (int i = 1; i <= 2; i++) { plan.add(new Phase("Calibration " + i + " of 2, eyes open", 2, 30)); plan.add(new Phase("Calibration " + i + " of 2, eyes closed", 1, 30)); }
            int nR = protocol == 1 ? 6 : 10, len = protocol == 1 ? 40 : 20;
            for (int i = 1; i <= nR; i++) { plan.add(tst(new Phase("Round " + i + " of " + nR + ", eyes open", 2, len))); plan.add(tst(new Phase("Round " + i + " of " + nR + ", eyes closed", 1, len))); }
        } else {
            for (int i = 1; i <= 2; i++) { plan.add(new Phase("Practice " + i + " of 2, eyes open", 2, 10)); plan.add(new Phase("Practice " + i + " of 2, eyes closed", 1, 10)); }
        }
        total = 0; for (Phase p : plan) { p.start = total; total += p.dur; }
        nTot = 0; nRight = 0; nSwitch = 0; nCaught = 0; sumDelay = 0; waiting = false; sumC = 0; sumO = 0; nC = 0; nO = 0; result = "";
        if (subjectRec.on) { message = "Stop the free recording first."; return; }
        ssEngine.scan();
        if (!subjectRec.start(full ? protoTag[protocol] : "practice")) { message = "Could not create the subject folder."; return; }
        idx = -1; t0 = System.currentTimeMillis(); running = true; lastTick = ssEngine.ticks; message = "";
        event("START", full ? protoName[protocol] : "practice"); event("CHECK", ssEngine.scanText.replace(",", ";"));
        StringBuilder pl = new StringBuilder(); for (Phase p : plan) pl.append(p.kind == 1 ? "C" : p.kind == 2 ? "O" : "R").append((int) p.dur).append(" ");
        event("PLAN", pl.toString().trim()); marker(M_START);
    }

    void event(String ev, String detail) { subjectRec.event(ev, detail); if (!ev.equals("TICK")) println("EyesRun " + ev + " " + detail); }
    int cueNow() { Phase p = phase(); return running && p != null ? p.kind : 0; }

    void marker(int v) {
        if (currentBoard instanceof BoardBrainFlow && ((DataSource) currentBoard).getMarkerChannel() != -1) ((Board) currentBoard).insertMarker(v);
    }

    float elapsed() { return (System.currentTimeMillis() - t0) / 1000.0; }
    Phase phase() { return idx >= 0 && idx < plan.size() ? plan.get(idx) : null; }
    boolean inTest() { Phase p = phase(); return full && p != null && p.test; }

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
            if (hasCal && i == 1) { if (!ssEngine.startCalibration(120, true)) { stop("Calibration could not start. " + ssEngine.status); return; } }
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
        subjectRec.stop((full ? "COMPLETED as planned (" + protoName[protocol] + "). " : "") + result);
        message = "Finished. Saved in\n" + subjectRec.lastSaved;
    }

    void stop(String why) {
        if (!running) return;
        float elapsedAtStop = elapsed(); running = false; ssEngine.cue = false; idx = -1; ssEngine.cancelCalibration();
        event("STOP", why); subjectRec.stop("STOPPED EARLY at " + nf(elapsedAtStop, 0, 0) + " s of " + nf(total, 0, 0) + " s (" + (full ? protoName[protocol] : "practice") + "): " + why);
        message = why + "\nSaved in " + subjectRec.lastSaved;
    }
}

class W_EyesExperiment extends Widget {
    ControlP5 localCP5; Button fullButton, practiceButton, stopButton, recButton, nextButton; Textfield subjectTF;

    W_EyesExperiment(PApplet _parent) {
        super(_parent);
        localCP5 = new ControlP5(ourApplet); localCP5.setGraphics(ourApplet, 0, 0); localCP5.setAutoDraw(false);
        subjectTF = localCP5.addTextfield("eyesSubjectTF").setPosition(x + 62, y + 6).setCaptionLabel("").setSize(130, 22).setFont(f2).setFocus(false)
            .setColor(color(26, 26, 26)).setColorBackground(color(255, 255, 255)).setColorValueLabel(OPENBCI_DARKBLUE).setColorForeground(OBJECT_BORDER_GREY)
            .setColorActive(isSelected_color).setColorCursor(color(26, 26, 26)).setText(subjectRec.subject).align(5, 10, 20, 40).setAutoClear(false);
        subjectTF.setDescription("Who is wearing the headset. Every run is saved in a folder with this name.");
        nextButton = mk("eyesNextSubject", "Next subject", 100, "Steps through the subjects that already have a folder.");
        nextButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed() && !subjectRec.on) { subjectRec.nextSubject(); subjectTF.setText(subjectRec.subject); } } });
        addDropdown("EyesProtocol", "Experiment", Arrays.asList("Standard", "Long blocks", "Baseline"), 0);
        fullButton = mk("eyesFullButton", "Start run", 190, "Starts the experiment chosen in the Experiment menu. Its plan is shown in the panel. Beeps cue every switch.");
        fullButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed()) { commitSubject(); eyesRun.start(true); } } });
        practiceButton = mk("eyesPracticeButton", "Practice (45 s)", 120, "Two short rounds to learn the beeps. Nothing is calibrated or scored.");
        practiceButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) { if (ssMenusClosed()) { commitSubject(); eyesRun.start(false); } } });
        stopButton = mk("eyesStopButton", "Stop", 70, "Stops the run or the free recording. What was recorded so far is kept.");
        stopButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) {
            if (!ssMenusClosed()) return;
            if (eyesRun.running) eyesRun.stop("Stopped."); else if (subjectRec.on) { subjectRec.stop("Free recording"); eyesRun.message = "Free recording saved in\n" + subjectRec.lastSaved; }
        } });
        recButton = mk("eyesRecButton", "Free recording", 120, "Records this subject with no cues, until you press Stop. Saved in the subject's folder like a run.");
        recButton.onRelease(new CallbackListener() { public void controlEvent(CallbackEvent e) {
            if (!ssMenusClosed() || eyesRun.running || subjectRec.on) return;
            if (!currentBoard.isStreaming()) { eyesRun.message = "Start the data stream first."; return; }
            commitSubject(); if (subjectRec.start("free")) eyesRun.message = "Free recording running. Press Stop to save it.";
        } });
    }

    void commitSubject() { if (!subjectRec.on) { subjectRec.setSubject(subjectTF.getText()); subjectTF.setText(subjectRec.subject); } }

    Button mk(String id, String label, int bw, String help) {
        Button b = createButton(localCP5, id, label, x, y, bw, 24, p5, 12, colorNotPressed, OPENBCI_DARKBLUE);
        b.setBorderColor(OBJECT_BORDER_GREY); b.setDescription(help); return b;
    }

    public void draw() {
        super.draw();
        EyesRun r = eyesRun; SSEngine e = ssEngine;
        pushStyle();
        textfieldUpdateHelper.checkTextfield(subjectTF);
        if (subjectRec.on) { if (!subjectTF.getText().equals(subjectRec.subject)) subjectTF.setText(subjectRec.subject); }
        else if (!subjectTF.isFocus() && !subjectTF.getText().equals(subjectRec.subject)) commitSubject();
        fill(OPENBCI_DARKBLUE); textFont(p5, 12); textAlign(LEFT, CENTER); text("Subject", x + 8, y + 17);
        String[] kn = subjectRec.known(); boolean isNew = java.util.Arrays.asList(kn).indexOf(subjectRec.subject) < 0;
        text((subjectRec.on ? "RECORDING  " + nf((System.currentTimeMillis() - subjectRec.t0) / 1000.0, 0, 0) + " s   " : "") + (isNew ? "new subject" : subjectRec.runsOf(subjectRec.subject) + " saved run" + (subjectRec.runsOf(subjectRec.subject) == 1 ? "" : "s")) + ", " + kn.length + " subject" + (kn.length == 1 ? "" : "s") + " on file", x + 310, y + 17);
        int px = x + 8, py = y + 64, pw = w - 16, ph = max(60, h - 64 - 112);
        EyesRun.Phase p = r.phase();
        color bg = color(235); color fg = OPENBCI_DARKBLUE; String big = subjectRec.on && !r.running ? "Recording " + subjectRec.subject : "Ready: " + subjectRec.subject, sub = r.message; String count = "";
        if (r.running && p != null) {
            float left = p.start + p.dur - r.elapsed();
            if (p.kind == 1) { bg = color(31, 47, 74); fg = WHITE; big = "Eyes closed"; }
            else if (p.kind == 2) { bg = color(37, 125, 224); fg = WHITE; big = "Eyes open"; }
            else big = "Get ready";
            sub = p.name; count = nf((int) ceil(max(left, 0)) / 60, 1) + ":" + nf((int) ceil(max(left, 0)) % 60, 2);
        }
        noStroke(); fill(bg); rect(px, py, pw, ph, 6);
        fill(fg); textAlign(CENTER, CENTER);
        if (r.running || subjectRec.on) {
            textFont(h2, 20); text(big, px + pw / 2, py + ph * .22);
            if (!count.equals("")) { textFont(h1, 32); text(count, px + pw / 2, py + ph * .52); }
            textFont(p4, 14); text(sub, px + pw / 2, py + ph * (count.equals("") ? .5 : .8));
        } else {
            // idle: the instructions for the chosen experiment
            textFont(h2, 16); textAlign(LEFT, TOP);
            text(r.protoName[r.protocol] + "  (" + r.protoLen[r.protocol] + ")   Subject: " + subjectRec.subject, px + 10, py + 8);
            textFont(p5, 12); int ly = py + 34, maxY = py + ph - 34;
            for (String s : r.protoHelp[r.protocol]) { if (ly < maxY) text(s, px + 10, ly); ly += 16; }
            ly += 4;
            for (String s : r.protoCommon) { if (ly < maxY) text(s, px + 10, ly); ly += 16; }
            textFont(p4, 14); textAlign(LEFT, BOTTOM); text(sub.replace("\n", "  "), px + 10, py + ph - 8);
        }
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
        boolean busy = r.running || subjectRec.on; fullButton.setLock(busy); practiceButton.setLock(busy); recButton.setLock(busy); nextButton.setLock(busy); subjectTF.setLock(busy);
        localCP5.draw();
    }

    public void screenResized() {
        super.screenResized();
        localCP5.setGraphics(ourApplet, 0, 0);
        subjectTF.setPosition(x + 62, y + 6); nextButton.setPosition(x + 200, y + 5);
        fullButton.setPosition(x + 8, y + 34); practiceButton.setPosition(x + 204, y + 34); recButton.setPosition(x + 330, y + 34); stopButton.setPosition(x + 456, y + 34);
    }
}
