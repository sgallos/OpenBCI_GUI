////////////////////////////////////////////////////////////////////////////////////////////
//
//    SS_Engine.pde
//
//    Shared back end for the three widgets added in this fork:
//      W_MTSpectrogram  (Multitaper Spectrogram)
//      W_StateSpace     (State Space Spectrogram, the model in SSModel.java)
//      W_EyesExperiment (Eyes Experiment)
//
//    Runs once per frame from DataProcessing.process(), whether or not a widget is open.
//    Ten times a second it computes a multitaper spectrum of the newest window of the GUI's filtered data for every channel
//    (the Multitaper picture). Every quarter second, once calibrated, it runs one step of the model.
//
//    Sebastian Gallo, December 2026
//
////////////////////////////////////////////////////////////////////////////////////////////

import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.AudioSystem;
import javax.sound.sampled.SourceDataLine;

SSEngine ssEngine;

class SSEngine {
    final int HIST = 240;                 // columns kept: 60 s at 4 per second
    final float BAD_UV = 100;             // smallest swing (2*BAD_UV peak to peak) that can count as noise
    int fs, nch, N, bufLen;
    double win = 2, step, acc = 0;
    double lastTs = -1, lastIdx = -1;
    long seen = 0;                        // samples seen since the stream started
    int ticks = 0;                        // number of updates so far

    // multitaper, every channel
    SSModel.MT mt;
    double[][][] Yr, Yi;
    double[][] mtP;                       // [freq][channel]
    // multitaper picture: its own window length and 10 updates per second, apart from the model's quarter-second clock
    final int DHIST = 600;                // columns kept: 60 s at 10 per second
    SSModel.MT mtD; double dWin = 2, dAcc = 0; int dTicks = 0;
    double[][][] dYr, dYi; double[][] dP;
    float[][][] mtHist;                   // [channel][column][freq], dB
    double mtMs = 0;                      // running average time of one multitaper update, ms

    // channel scan
    boolean[] good;
    String[] why;
    String scanText = "Channels not scanned yet.";

    // calibration and model
    SSModel model;
    volatile boolean fitting = false;
    volatile String status = "Not calibrated.";
    int[] used = new int[0];
    int dsp = 0;                          // index into used[] of the channel shown
    float[][] cal; boolean[] calCue; int calN = 0, calLen = 0; boolean calCued = false, calibrating = false;
    boolean cue = false;                  // set by the eyes experiment: true while eyes are closed
    float[][] ssHist;                     // [column][freq] dB, model estimate on the shown channel
    float[] pOnHist; boolean[] onHist, badHist;
    float bandLo = 7.5, bandHi = 13.5;
    double alphaDb = Double.NaN, alphaLoDb = Double.NaN, alphaHiDb = Double.NaN;   // model estimate and 95% band at the strongest band frequency
    double mtAlphaDb = Double.NaN;        // plain multitaper, mean over the band, shown channel
    boolean lastBad = false;

    SSEngine() {
        fs = currentBoard.getSampleRate(); nch = nchan; bufLen = getCurrentBoardBufferSize();
        configure(2);
        good = new boolean[nch]; why = new String[nch];
        for (int c = 0; c < nch; c++) { good[c] = true; why[c] = ""; }
    }

    void configure(double _win) {
        win = _win; N = (int) Math.round(win * fs); step = fs / 4.0;
        mt = new SSModel.MT(fs, 2, 1, 45);
        int nF = mt.f.length;
        Yr = new double[nF][nch][3]; Yi = new double[nF][nch][3]; mtP = new double[nF][nch];
        if (mtD == null) configureDisplay(dWin);
        pOnHist = new float[HIST]; onHist = new boolean[HIST]; badHist = new boolean[HIST];
        java.util.Arrays.fill(pOnHist, Float.NaN);
        ssHist = null; model = null; status = "Not calibrated.";
    }

    void configureDisplay(double w) {
        dWin = w; SSModel.MT d = new SSModel.MT(fs, w, 1, 45, w >= 2 ? 2.0 : 1.5);    // 2 s: 2 Hz resolution. 1 s: 3 Hz, reacts twice as fast
        int nF = d.f.length; dYr = new double[nF][nch][3]; dYi = new double[nF][nch][3]; dP = new double[nF][nch];
        float[][][] h = new float[nch][DHIST][nF]; for (float[][] a : h) for (float[] b : a) java.util.Arrays.fill(b, Float.NaN);
        mtHist = h; dTicks = 0; mtD = d;
    }

    void dtick(int back) {
        long t0 = System.nanoTime(); int col = dTicks % DHIST, nF = mtD.f.length;
        int[] all = new int[nch]; for (int c = 0; c < nch; c++) all[c] = c;
        mtD.coeffs(window(all, mtD.N, back), dYr, dYi); mtD.power(dYr, dYi, dP);
        for (int c = 0; c < nch; c++) for (int j = 0; j < nF; j++) mtHist[c][col][j] = (float) (10 * Math.log10(Math.max(dP[j][c], 1e-12)));
        dTicks++; mtMs = .95 * mtMs + .05 * (System.nanoTime() - t0) / 1e6;
    }

    // number of samples that arrived since the last frame, from the timestamp and sample index of the newest rows
    int countNew() {
        List<double[]> d = currentBoard.getData(bufLen);
        int ts = currentBoard.getTimestampChannel(), si = currentBoard.getSampleIndexChannel(), n = d.size();
        if (n == 0) return 0;
        int k = 0;
        if (lastTs < 0) k = 0;
        else {
            while (k < n) { double[] r = d.get(n - 1 - k); if (r[ts] == lastTs && r[si] == lastIdx) break; k++; }
            if (k == n) k = (int) Math.min(n, step);     // lost track (a gap): take one step
        }
        double[] r = d.get(n - 1); lastTs = r[ts]; lastIdx = r[si];
        return k;
    }

    void onNewData() {
        if (!currentBoard.isStreaming()) { lastTs = -1; return; }
        int n = countNew();
        if (n <= 0) return;
        seen += n;
        if (subjectRec != null && subjectRec.on) subjectRec.samples(n, eyesRun != null ? eyesRun.cueNow() : 0);
        if (calibrating) {
            for (int i = n - 1; i >= 0 && calN < calLen; i--) {
                for (int q = 0; q < used.length; q++) cal[q][calN] = dataProcessingFilteredBuffer[used[q]][bufLen - 1 - i];
                calCue[calN] = cue; calN++;
            }
            if (calN >= calLen) finishCalibration();
        }
        dAcc += n; double ds = fs / 10.0;
        while (dAcc >= ds) { dAcc -= ds; if (seen >= 2 * fs) dtick((int) Math.floor(dAcc)); }
        acc += n;
        while (acc >= step) { acc -= step; if (seen >= 2 * fs) tick((int) Math.floor(acc)); }
        if (eyesRun != null) eyesRun.update();
    }

    float[][] window(int[] chans, int len, int back) {
        float[][] x = new float[chans.length][len];
        for (int q = 0; q < chans.length; q++) System.arraycopy(dataProcessingFilteredBuffer[chans[q]], bufLen - back - len, x[q], 0, len);
        return x;
    }

    void tick(int back) {
        int col = ticks % HIST, nF = mt.f.length;
        int[] all = new int[nch]; for (int c = 0; c < nch; c++) all[c] = c;
        float[][] x = window(all, mt.N, back);
        mt.coeffs(x, Yr, Yi); mt.power(Yr, Yi, mtP);
        pOnHist[col] = Float.NaN; onHist[col] = false; badHist[col] = false;
        SSModel m = model;
        if (m != null && !fitting) {
            float[][] xm = window(used, m.N, back);
            boolean bad = false;
            for (int q = 0; q < used.length && !bad; q++) {
                if (is_railed != null && is_railed[used[q]].is_railed) bad = true;
                float mn = Float.MAX_VALUE, mx = -Float.MAX_VALUE;
                for (float v : xm[q]) { if (v < mn) mn = v; if (v > mx) mx = v; }
                if (ppThr != null && mx - mn > ppThr[q]) bad = true;
            }
            m.step(xm, bad); lastBad = bad;
            int best = 0; double bv = -1, s = 0; int nb = 0;
            for (int j = 0; j < m.nF; j++) {
                ssHist[col][j] = (float) (10 * Math.log10(Math.max(m.P[j][dsp], 1e-12)));
                if (m.band[j]) { double a = sq(m.ur[j][dsp]) + sq(m.ui[j][dsp]); if (peakW != null && peakW[j] > bv) { bv = peakW[j]; best = j; } }
            }
            alphaDb = 10 * Math.log10(m.P[best][dsp]); alphaLoDb = 10 * Math.log10(m.lo[best][dsp]); alphaHiDb = 10 * Math.log10(m.hi[best][dsp]);
            pOnHist[col] = (float) m.pOn; onHist[col] = m.on; badHist[col] = bad;
        }
        if (used.length > 0) {
            double s = 0; int nb = 0;
            for (int j = 0; j < nF; j++) if (mt.f[j] >= bandLo && mt.f[j] <= bandHi) { s += mtP[j][used[dsp]]; nb++; }
            mtAlphaDb = 10 * Math.log10(s / nb);
        }
        ticks++;
    }

    float[] ppThr;    // per used channel: swing above which a window counts as noisy
    double[] peakW;   // per model frequency: size of the high-state signal on the shown channel

    // ---------- channel scan: which electrodes are giving usable signal ----------
    void scan() {
        int L = 5 * fs;
        if (seen < L) { scanText = "Scan needs 5 s of streaming data."; return; }
        StringBuilder ok = new StringBuilder(), dropped = new StringBuilder();
        for (int c = 0; c < nch; c++) {
            good[c] = true; why[c] = "";
            if (!currentBoard.isEXGChannelActive(c)) { good[c] = false; why[c] = "off"; }
            else if (is_railed != null && is_railed[c].is_railed) { good[c] = false; why[c] = "railed"; }
            else {
                float[] raw = dataProcessingRawBuffer[c], flt = dataProcessingFilteredBuffer[c]; int o = bufLen - L;
                double sx = 0, sy = 0, sxx = 0, sxy = 0;
                for (int i = 0; i < L; i++) { sx += i; sy += raw[o + i]; sxx += (double) i * i; sxy += (double) i * raw[o + i]; }
                double b = (L * sxy - sx * sy) / (L * sxx - sx * sx), a = (sy - b * sx) / L, var = 0, mains = 0;
                for (int hz = 50; hz <= 60; hz += 10) {
                    double re = 0, im = 0;
                    for (int i = 0; i < L; i++) { double v = raw[o + i] - a - b * i, ph = 2 * Math.PI * hz * i / fs; re += v * Math.cos(ph); im += v * Math.sin(ph); }
                    mains = Math.max(mains, 2 * (re * re + im * im) / ((double) L * L));
                }
                for (int i = 0; i < L; i++) { double v = raw[o + i] - a - b * i; var += v * v; }
                var /= L;
                double mu = 0, rms = 0; for (int i = 0; i < L; i++) mu += flt[o + i]; mu /= L;
                for (int i = 0; i < L; i++) rms += sq(flt[o + i] - mu); rms = Math.sqrt(rms / L);
                if (var > 0 && mains / var > 0.8) { good[c] = false; why[c] = "mains noise"; }
                else if (rms < 0.3) { good[c] = false; why[c] = "flat"; }
                else if (rms > 150) { good[c] = false; why[c] = "too large"; }
            }
            if (good[c]) ok.append(c + 1).append(" "); else dropped.append(c + 1).append(" (").append(why[c]).append(")  ");
        }
        scanText = "Using channels: " + (ok.length() == 0 ? "none" : ok.toString().trim()) + (dropped.length() == 0 ? "" : "    Dropped: " + dropped.toString().trim());
        // all channels reading the same thing: the shared ear reference is dominating (seen in two 25 December recordings)
        ArrayList<Double> cs = new ArrayList<Double>(); int o2 = bufLen - L;
        for (int a = 0; a < nch; a++) for (int b = a + 1; b < nch; b++) if (good[a] && good[b]) {
            float[] xa = dataProcessingFilteredBuffer[a], xb = dataProcessingFilteredBuffer[b]; double ma = 0, mb = 0, saa = 0, sbb = 0, sab = 0;
            for (int i = 0; i < L; i++) { ma += xa[o2 + i]; mb += xb[o2 + i]; } ma /= L; mb /= L;
            for (int i = 0; i < L; i++) { double u = xa[o2 + i] - ma, v = xb[o2 + i] - mb; saa += u * u; sbb += v * v; sab += u * v; }
            if (saa > 0 && sbb > 0) cs.add(sab / Math.sqrt(saa * sbb));
        }
        if (cs.size() >= 3) { java.util.Collections.sort(cs); if (cs.get(cs.size() / 2) > .95) scanText += "    WARNING: channels look identical, check the ear clips."; }
        println("SSEngine scan: " + scanText);
    }

    // ---------- calibration ----------
    boolean startCalibration(int seconds, boolean cued) {
        if (fitting || calibrating) return false;
        scan();
        int n = 0; for (boolean g : good) if (g) n++;
        if (seen < 5 * fs || n == 0) { status = n == 0 ? "No usable channels. Check the electrodes and rescan." : "Start the data stream and wait 5 s."; return false; }
        used = new int[n]; n = 0; for (int c = 0; c < nch; c++) if (good[c]) used[n++] = c;
        calLen = seconds * fs; cal = new float[used.length][calLen]; calCue = new boolean[calLen]; calN = 0; calCued = cued; calibrating = true; model = null;
        status = "Calibrating...";
        return true;
    }

    void cancelCalibration() { if (calibrating) { calibrating = false; status = "Calibration stopped."; } }

    float calProgress() { return calLen == 0 ? 0 : (float) calN / calLen; }

    void finishCalibration() {
        calibrating = false; fitting = true; status = "Fitting the model...";
        final float[][] X = cal; final boolean[] cu = calCued ? calCue : null; final double w = win; final int f = fs; final int[] us = used;
        new Thread(new Runnable() { public void run() {
            try {
                // noisy window: a channel swings more than 3 times its own typical swing (and more than 2*BAD_UV)
                int NN = (int) Math.round(w * f), W = X[0].length / NN; boolean[] skip = new boolean[W]; float[] thr = new float[X.length];
                for (int q = 0; q < X.length; q++) {
                    float[] pp = new float[W];
                    for (int i = 0; i < W; i++) {
                        float mn = Float.MAX_VALUE, mx = -Float.MAX_VALUE;
                        for (int t = i * NN; t < (i + 1) * NN; t++) { if (X[q][t] < mn) mn = X[q][t]; if (X[q][t] > mx) mx = X[q][t]; }
                        pp[i] = mx - mn;
                    }
                    float[] srt = pp.clone(); java.util.Arrays.sort(srt); thr[q] = Math.max(2 * BAD_UV, 3 * srt[W / 2]);
                    for (int i = 0; i < W; i++) if (pp[i] > thr[q]) skip[i] = true;
                }
                // cued calibration: leave out the windows that touch the first 4 s after each switch (eye movement, and alpha takes a moment to appear or fade)
                if (cu != null) for (int i = 0; i < W; i++) {
                    int a = Math.max(1, i * NN - 4 * f), b = Math.min(cu.length, (i + 1) * NN);
                    for (int t = a; t < b; t++) if (cu[t] != cu[t - 1]) { skip[i] = true; break; }
                }
                // the person's own rhythm: strongest peak between 7.5 and 13.5 Hz, then a band 1.5 Hz either side of it
                double[] pk = SSModel.findPeak(X, f, skip, w, 7.5, 13.5);
                bandLo = (float) (pk[0] - 1.5); bandHi = (float) (pk[0] + 1.5);
                SSModel m = SSModel.fit(X, f, bandLo, bandHi, skip, w, cu);
                double[] pw = new double[m.nF]; int d = 0; double best = -1;
                for (int q = 0; q < us.length; q++) { double s = 0; for (int j = 0; j < m.nF; j++) if (m.band[j]) s += (sq(m.ur[j][q]) + sq(m.ui[j][q])) * m.ev[j]; if (s > best) { best = s; d = q; } }
                for (int j = 0; j < m.nF; j++) pw[j] = m.band[j] ? (sq(m.ur[j][d]) + sq(m.ui[j][d])) * m.ev[j] : 0;
                float[][] h = new float[HIST][m.nF]; for (float[] r : h) java.util.Arrays.fill(r, Float.NaN);
                dsp = d; peakW = pw; ssHist = h; ppThr = thr; model = m;
                status = "Model running on " + us.length + " ch, showing ch " + (us[d] + 1) + ". Own peak " + nf((float) pk[0], 0, 1) + " Hz. High state in " + Math.round(100 * m.calOnFraction) + "% of calibration."
                       + (m.calOnFraction < .05 || pk[1] < 1 ? "  WEAK: little rhythm found, recalibrate with longer eyes-closed stretches." : "");
                println("SSEngine fit: " + status);
            } catch (Exception e) {
                status = "Fit failed: " + e.getMessage(); println("SSEngine fit failed: " + e);
            }
            fitting = false;
        } }).start();
    }

    double sq(double a) { return a * a; }
}

// ---------- drawing helpers shared by the widgets ----------

// dark blue, blue, cyan, yellow, red
color ssColor(float t) {
    if (Float.isNaN(t)) return color(40);
    t = constrain(t, 0, 1);
    float[][] s = {{0, 0, 90}, {20, 60, 220}, {0, 200, 220}, {250, 230, 40}, {220, 30, 20}};
    float u = t * 4; int i = min(3, (int) u); float fr = u - i;
    return color(lerp(s[i][0], s[i + 1][0], fr), lerp(s[i][1], s[i + 1][1], fr), lerp(s[i][2], s[i + 1][2], fr));
}

// draws a scrolling time by frequency picture. hist: [column][freq] in dB, newest column = (ticks-1) % hist.length.
// show: how many of the newest columns to draw, covering span seconds.
// Colour range: 5th to 99th percentile of the quiet columns only. A column counts as a noise burst when its middle value sits more than
// 6 dB above the usual column, and is left out, so a burst of very high power no longer squashes everything else. The range also moves
// only a little each frame, so it cannot jump.
void ssDrawSpectrogram(PImage img, float[][] hist, double[] f, float fMax, int ticks, float[] range, int show, float span, int px, int py, int pw, int ph, String title) {
    int cols = hist.length, nF = 0; while (nF < f.length && f[nF] <= fMax + 1e-6) nF++;
    show = min(show, min(cols, img.width));
    float[] cm = new float[show], tmp = new float[nF]; int nc = 0;
    for (int c = 0; c < show; c++) {
        int k = ticks - show + c; cm[c] = Float.NaN; if (k < 0) continue;
        float[] h = hist[k % cols]; if (Float.isNaN(h[0])) continue;
        System.arraycopy(h, 0, tmp, 0, nF); java.util.Arrays.sort(tmp); cm[c] = tmp[nF / 2]; nc++;
    }
    if (nc > 8) {
        float[] s = new float[nc]; int i = 0; for (float v : cm) if (!Float.isNaN(v)) s[i++] = v;
        java.util.Arrays.sort(s); float usual = s[nc / 2];
        float[] vals = new float[nc * nF]; int n = 0;
        for (int c = 0; c < show; c++) if (!Float.isNaN(cm[c]) && cm[c] <= usual + 6) { float[] h = hist[(ticks - show + c) % cols]; for (int j = 0; j < nF; j++) vals[n++] = h[j]; }
        float[] v = java.util.Arrays.copyOf(vals, n); java.util.Arrays.sort(v);
        float lo = v[(int) (.05 * n)], hi = v[(int) (.99 * n)]; if (hi - lo < 10) hi = lo + 10;
        if (range[2] == 0) { range[0] = lo; range[1] = hi; range[2] = 1; } else { range[0] += .03 * (lo - range[0]); range[1] += .03 * (hi - range[1]); }
    }
    float lo = range[0], hi = range[1];
    img.loadPixels();
    for (int c = 0; c < show; c++) {
        int k = ticks - show + c; float[] h = k < 0 ? null : hist[k % cols];
        for (int j = 0; j < nF; j++) {
            int row = (int) ((nF - 1 - j) * (float) img.height / nF), row2 = (int) ((nF - j) * (float) img.height / nF);
            color col = h == null ? color(40) : ssColor((h[j] - lo) / (hi - lo));
            for (int r = row; r < row2; r++) img.pixels[r * img.width + c] = col;
        }
    }
    img.updatePixels();
    pushStyle();
    int ax = px + 46, ay = py + 22, aw = pw - 46 - 64, ah = ph - 22 - 34;
    if (aw > 20 && ah > 20) {
        image(img, ax, ay, aw, ah, 0, 0, show, img.height);
        noFill(); stroke(OPENBCI_DARKBLUE); rect(ax, ay, aw, ah);
        fill(OPENBCI_DARKBLUE); textFont(p5, 12); textAlign(LEFT, BOTTOM); text(title, ax, ay - 4);
        textAlign(RIGHT, CENTER);
        float f0 = (float) f[0], df = (float) (f[1] - f[0]);
        for (int hz = 5; hz <= fMax; hz += 5) { float yy = ay + ah - (hz - f0 + df / 2) / (fMax - f0 + df) * ah; line(ax - 3, yy, ax, yy); text(hz, ax - 6, yy); }
        textAlign(CENTER, TOP);
        for (int q = 0; q <= 4; q++) { float xx = ax + aw - q / 4.0 * aw; line(xx, ay + ah, xx, ay + ah + 3); text(q == 0 ? "now" : "-" + round(q * span / 4) + " s", xx, ay + ah + 5); }
        textAlign(CENTER, CENTER); pushMatrix(); translate(px + 10, ay + ah / 2); rotate(-HALF_PI); text("Frequency (Hz)", 0, 0); popMatrix();
        int bx = ax + aw + 12; noStroke();
        for (int i = 0; i < ah; i++) { fill(ssColor(1 - i / (float) ah)); rect(bx, ay + i, 12, 1); }
        noFill(); stroke(OPENBCI_DARKBLUE); rect(bx, ay, 12, ah);
        fill(OPENBCI_DARKBLUE); textAlign(LEFT, CENTER);
        text(round(hi) + " dB", bx + 16, ay + 6); text(round(lo) + " dB", bx + 16, ay + ah - 6);
    }
    popStyle();
}

// ---------- beeps for the eyes experiment ----------
void ssBeep(final float[] hz, final float[] sec) {
    new Thread(new Runnable() { public void run() {
        try {
            float rate = 44100; AudioFormat af = new AudioFormat(rate, 16, 1, true, false);
            SourceDataLine line = AudioSystem.getSourceDataLine(af); line.open(af, 8192); line.start();
            for (int k = 0; k < hz.length; k++) {
                int n = (int) (sec[k] * rate); byte[] b = new byte[2 * n];
                for (int i = 0; i < n; i++) {
                    double env = Math.min(1, Math.min(i, n - i) / (0.01 * rate));
                    short v = hz[k] <= 0 ? 0 : (short) (Math.sin(2 * Math.PI * hz[k] * i / rate) * 12000 * env);
                    b[2 * i] = (byte) (v & 0xff); b[2 * i + 1] = (byte) ((v >> 8) & 0xff);
                }
                line.write(b, 0, b.length);
            }
            line.drain(); line.close();
        } catch (Exception e) { println("ssBeep: " + e); }
    } }).start();
}
