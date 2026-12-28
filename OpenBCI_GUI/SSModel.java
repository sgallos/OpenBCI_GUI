// SSModel.java
// Real-time state space multitaper model (Sebastian Gallo, V6), ported from MATLAB (fit_v6.m, rt_step_v6.m).
// Plain Java with no Processing dependencies so it can be tested on its own (see tests_ss/TestSS.java).
//
// The model, per frequency in the band: two states with channel covariance Q1 (low) and Q2 (high), one on/off state shared by the
// whole band (the shared discrete state follows Garwood et al. 2021), tracked by a causal forward filter on interleaved windows.
// Low state and frequencies outside the band: fading average with a chi-square band.
// High state: signal with channel pattern u. s = vn*w'y is its best linear estimate per taper and X = 2*sum|s|^2/vn is noncentral
// chi-square with 6 degrees of freedom, so the 95% band needs no assumption about the signal size.

public class SSModel {

    // ---------- multitaper front end: DPSS tapers and Fourier coefficients at chosen frequencies ----------
    public static class MT {
        public final int fs, N, K = 3;
        public final double win;
        public final double[] f;
        public final double[][] tp;      // [K][N]
        final double[][] cosT, sinT;     // [nF][N]

        public MT(int fs, double win, double fLo, double fHi) { this(fs, win, fLo, fHi, 2.0); }
        public MT(int fs, double win, double fLo, double fHi, double TW) {
            this.fs = fs; this.win = win; N = (int) Math.round(win * fs);
            int n = (int) Math.floor((fHi - fLo) * win + 1e-9) + 1;
            f = new double[n]; cosT = new double[n][N]; sinT = new double[n][N];
            for (int j = 0; j < n; j++) {
                f[j] = fLo + j / win;
                long b = Math.round(f[j] * win);
                for (int i = 0; i < N; i++) { double a = 2 * Math.PI * b * i / N; cosT[j][i] = Math.cos(a); sinT[j][i] = Math.sin(a); }
            }
            tp = dpss(N, TW, K);
        }

        // x: [channel][N] newest window. Yr, Yi: [nF][channel][K]
        public void coeffs(float[][] x, double[][][] Yr, double[][][] Yi) {
            int M = x.length; double[] t = new double[N];
            for (int c = 0; c < M; c++) {
                double mu = 0; for (int i = 0; i < N; i++) mu += x[c][i]; mu /= N;
                for (int k = 0; k < K; k++) {
                    for (int i = 0; i < N; i++) t[i] = (x[c][i] - mu) * tp[k][i];
                    for (int j = 0; j < f.length; j++) {
                        double re = 0, im = 0; double[] cs = cosT[j], sn = sinT[j];
                        for (int i = 0; i < N; i++) { re += t[i] * cs[i]; im -= t[i] * sn[i]; }
                        Yr[j][c][k] = re; Yi[j][c][k] = im;
                    }
                }
            }
        }

        // plain multitaper power, uV^2/Hz: [nF][channel]
        public void power(double[][][] Yr, double[][][] Yi, double[][] P) {
            for (int j = 0; j < f.length; j++) for (int c = 0; c < P[j].length; c++) {
                double s = 0; for (int k = 0; k < K; k++) s += Yr[j][c][k] * Yr[j][c][k] + Yi[j][c][k] * Yi[j][c][k];
                P[j][c] = 2 * s / K / fs;
            }
        }
    }

    // ---------- model ----------
    public int fs, N, M, nP, nF, nCal;
    public double win, lam = .7, prior = 3, pSw = .9, kapF = .25, dd = .7, kap, calOnFraction;
    public double[] f;
    public boolean[] band;
    public double[][] A = {{.95, .05}, {.05, .95}};
    // unsupervised fit: sort calibration windows by band power relative to the neighbouring frequencies (true), or by band power alone (false, the V6 MATLAB rule)
    public static boolean ratioInit = true;
    public MT mt;
    double[][][][] Lr, Li;   // [state][freq][M][M] lower Cholesky factor of Q
    double[][] ld;           // [state][freq]
    double[][][] Qd;         // [state][freq][M] diagonal of Q
    public double[][] ur, ui; double[][] wr, wi;   // [freq][M]
    double[] vn, ev;
    // state
    double[][] pb; int cur = 0; long kk = 0; double[][] Cd; double[] nn, pp;
    double[][][] Yr, Yi;
    // outputs of the newest step
    public double[][] P, lo, hi;   // [freq][M]
    public double pOn = Double.NaN;
    public boolean on = false;

    // X: [channel][samples] calibration data. cue: per sample, true while the high state is expected, or null for the unsupervised fit.
    // skip: per window, true for noisy windows to leave out, or null.
    public static SSModel fit(float[][] X, int fs, double bandLo, double bandHi, boolean[] skip, double win, boolean[] cue) {
        SSModel m = new SSModel();
        m.fs = fs; m.win = win; m.M = X.length; m.mt = new MT(fs, win, 3, 30); m.N = m.mt.N; m.f = m.mt.f; m.nF = m.f.length; m.nP = (int) Math.round(4 * win);
        int M = m.M, nF = m.nF, N = m.N, K = 3;
        m.band = new boolean[nF]; for (int j = 0; j < nF; j++) m.band[j] = m.f[j] >= bandLo - 1e-9 && m.f[j] <= bandHi + 1e-9;
        int W0 = X[0].length / N;
        java.util.ArrayList<double[][][]> yr = new java.util.ArrayList<double[][][]>(), yi = new java.util.ArrayList<double[][][]>();
        java.util.ArrayList<Boolean> cl = new java.util.ArrayList<Boolean>();
        float[][] xw = new float[M][N];
        for (int w = 0; w < W0; w++) {
            if (skip != null && w < skip.length && skip[w]) continue;
            for (int c = 0; c < M; c++) System.arraycopy(X[c], w * N, xw[c], 0, N);
            double[][][] a = new double[nF][M][K], b = new double[nF][M][K];
            m.mt.coeffs(xw, a, b); yr.add(a); yi.add(b);
            if (cue != null) { int s = 0; for (int i = 0; i < N; i++) if (cue[w * N + i]) s++; cl.add(s > N / 2.0); }
        }
        int W = yr.size();
        if (W < 8) throw new RuntimeException("Calibration too short: " + W + " clean windows");
        double[][] pw = new double[W][nF];
        for (int w = 0; w < W; w++) for (int j = 0; j < nF; j++) {
            double s = 0; for (int c = 0; c < M; c++) for (int k = 0; k < K; k++) s += sq(yr.get(w)[j][c][k]) + sq(yi.get(w)[j][c][k]);
            pw[w][j] = s / K;
        }
        boolean[] lab = new boolean[W];
        int nIt = 8;
        if (cue != null) {
            for (int w = 0; w < W; w++) lab[w] = cl.get(w);
            m.A = transitions(lab); nIt = 1;
        } else {
            double[] a = new double[W]; int nb = 0;
            for (int j = 0; j < nF; j++) if (m.band[j]) {
                nb++; double[] col = new double[W]; for (int w = 0; w < W; w++) col[w] = pw[w][j];
                java.util.Arrays.sort(col); double med = W % 2 == 1 ? col[W / 2] : .5 * (col[W / 2 - 1] + col[W / 2]);
                for (int w = 0; w < W; w++) a[w] += pw[w][j] / med;
            }
            // neighbouring frequencies on both sides of the band, so a window that is loud everywhere does not count as the rhythm
            double[] fl = new double[W]; int nfl = 0;
            if (ratioInit) for (int j = 0; j < nF; j++) if (!m.band[j] && ((m.f[j] >= 4 && m.f[j] <= bandLo - 1) || (m.f[j] >= bandHi + 1 && m.f[j] <= 20))) {
                nfl++; double[] col = new double[W]; for (int w = 0; w < W; w++) col[w] = pw[w][j];
                java.util.Arrays.sort(col); double med = W % 2 == 1 ? col[W / 2] : .5 * (col[W / 2 - 1] + col[W / 2]);
                for (int w = 0; w < W; w++) fl[w] += pw[w][j] / med;
            }
            double th = 0; for (int w = 0; w < W; w++) { a[w] = Math.log(a[w] / nb) - (nfl > 0 ? Math.log(fl[w] / nfl) : 0); th += a[w]; } th /= W;
            for (int it = 0; it < 20; it++) {
                double s1 = 0, s0 = 0; int n1 = 0, n0 = 0;
                for (int w = 0; w < W; w++) if (a[w] > th) { s1 += a[w]; n1++; } else { s0 += a[w]; n0++; }
                if (n1 == 0 || n0 == 0) break;
                th = (s1 / n1 + s0 / n0) / 2;
            }
            for (int w = 0; w < W; w++) lab[w] = a[w] > th;
        }
        double[][][][] Qr = new double[2][nF][M][M], Qi = new double[2][nF][M][M];
        m.Lr = new double[2][nF][M][M]; m.Li = new double[2][nF][M][M]; m.ld = new double[2][nF];
        for (int it = 0; it < nIt; it++) {
            for (int j = 0; j < nF; j++) for (int s = 0; s < 2; s++) {
                double[][] qr = Qr[s][j], qi = Qi[s][j]; int cnt = 0;
                for (double[] r : qr) java.util.Arrays.fill(r, 0); for (double[] r : qi) java.util.Arrays.fill(r, 0);
                for (int pass = 0; pass < 2 && cnt == 0; pass++)
                    for (int w = 0; w < W; w++) {
                        if (pass == 0 && m.band[j] && lab[w] != (s == 1)) continue;
                        cnt++; double[][] ar = yr.get(w)[j], ai = yi.get(w)[j];
                        for (int p = 0; p < M; p++) for (int q = 0; q < M; q++) for (int k = 0; k < K; k++) {
                            qr[p][q] += (ar[p][k] * ar[q][k] + ai[p][k] * ai[q][k]) / K;
                            qi[p][q] += (ai[p][k] * ar[q][k] - ar[p][k] * ai[q][k]) / K;
                        }
                    }
                double tr = 0;
                for (int p = 0; p < M; p++) for (int q = 0; q < M; q++) { qr[p][q] /= cnt; qi[p][q] /= cnt; }
                for (int p = 0; p < M; p++) for (int q = p; q < M; q++) {
                    double r = .5 * (qr[p][q] + qr[q][p]), i = .5 * (qi[p][q] - qi[q][p]);
                    qr[p][q] = r; qr[q][p] = r; qi[p][q] = i; qi[q][p] = -i;
                }
                for (int p = 0; p < M; p++) tr += qr[p][p];
                for (int p = 0; p < M; p++) { qr[p][p] += .02 * tr / M; qi[p][p] = 0; }
                m.ld[s][j] = chol(qr, qi, m.Lr[s][j], m.Li[s][j]);
            }
            if (nIt == 1) break;
            double[][] LL = new double[W][2];
            for (int j = 0; j < nF; j++) if (m.band[j]) for (int s = 0; s < 2; s++)
                for (int w = 0; w < W; w++) LL[w][s] += m.kapF * (-3 * m.ld[s][j] - quad(m.Lr[s][j], m.Li[s][j], yr.get(w)[j], yi.get(w)[j]));
            double[] g2 = fwdback(LL, m.A); boolean[] nw = new boolean[W]; boolean same = true;
            for (int w = 0; w < W; w++) { nw[w] = g2[w] > .5; if (nw[w] != lab[w]) same = false; }
            m.A = transitions(nw);
            if (same) break;
            lab = nw;
        }
        int n1 = 0; for (boolean b : lab) if (b) n1++;
        m.nCal = Math.max(1, W - n1); m.calOnFraction = (double) n1 / W;
        m.Qd = new double[2][nF][M]; m.ur = new double[nF][M]; m.ui = new double[nF][M]; m.wr = new double[nF][M]; m.wi = new double[nF][M]; m.vn = new double[nF]; m.ev = new double[nF];
        for (int j = 0; j < nF; j++) {
            for (int s = 0; s < 2; s++) for (int p = 0; p < M; p++) m.Qd[s][j][p] = Qr[s][j][p][p];
            if (!m.band[j]) continue;
            double[][] dr = new double[M][M], di = new double[M][M]; double tr = 0;
            for (int p = 0; p < M; p++) { tr += Qr[0][j][p][p]; for (int q = 0; q < M; q++) { dr[p][q] = Qr[1][j][p][q] - Qr[0][j][p][q]; di[p][q] = Qi[1][j][p][q] - Qi[0][j][p][q]; } }
            double e = topEig(dr, di, m.ur[j], m.ui[j]);
            cholSolve(m.Lr[0][j], m.Li[0][j], m.ur[j], m.ui[j], m.wr[j], m.wi[j]);
            double uw = 0; for (int p = 0; p < M; p++) uw += m.ur[j][p] * m.wr[j][p] + m.ui[j][p] * m.wi[j][p];
            m.vn[j] = 1 / uw; m.ev[j] = Math.max(e, 1e-6 * tr / M);
        }
        m.kap = ewmaKappa(m.mt.tp, m.lam, (double) N / m.nP, m.nP);
        ciTable();
        m.reset();
        return m;
    }

    // the person's own rhythm: frequency in [lo, hi] where the typical (median over windows) power stands highest above a straight line
    // fitted to the spectrum on both sides (3 to 6.5 Hz and 15 to 30 Hz, log power against log frequency). Returns {peak Hz, height in dB}.
    public static double[] findPeak(float[][] X, int fs, boolean[] skip, double win, double lo, double hi) {
        MT mt = new MT(fs, win, 3, 30); int N = mt.N, nF = mt.f.length, M = X.length, W0 = X[0].length / N;
        java.util.ArrayList<double[]> rows = new java.util.ArrayList<double[]>(); float[][] xw = new float[M][N]; double[][][] a = new double[nF][M][3], b = new double[nF][M][3];
        for (int w = 0; w < W0; w++) { if (skip != null && w < skip.length && skip[w]) continue;
            for (int c = 0; c < M; c++) System.arraycopy(X[c], w * N, xw[c], 0, N); mt.coeffs(xw, a, b); double[] r = new double[nF];
            for (int j = 0; j < nF; j++) for (int c = 0; c < M; c++) for (int k = 0; k < 3; k++) r[j] += sq(a[j][c][k]) + sq(b[j][c][k]); rows.add(r); }
        int W = rows.size(); double[] p = new double[nF]; double[] col = new double[W];
        for (int j = 0; j < nF; j++) { for (int w = 0; w < W; w++) col[w] = rows.get(w)[j]; java.util.Arrays.sort(col); p[j] = 10 * Math.log10(col[W / 2]); }
        double sx = 0, sy = 0, sxx = 0, sxy = 0; int n = 0;
        for (int j = 0; j < nF; j++) if ((mt.f[j] >= 3 && mt.f[j] <= 6.5) || (mt.f[j] >= 15 && mt.f[j] <= 30)) { double x = Math.log10(mt.f[j]); sx += x; sy += p[j]; sxx += x * x; sxy += x * p[j]; n++; }
        double sl = (n * sxy - sx * sy) / (n * sxx - sx * sx), ic = (sy - sl * sx) / n, best = -1e9, pk = Double.NaN;
        for (int j = 0; j < nF; j++) if (mt.f[j] >= lo - 1e-9 && mt.f[j] <= hi + 1e-9) { double r = p[j] - ic - sl * Math.log10(mt.f[j]); if (r > best) { best = r; pk = mt.f[j]; } }
        return new double[] {pk, best};
    }

    public void reset() {
        pb = new double[nP][2]; for (double[] r : pb) { r[0] = .5; r[1] = .5; }
        cur = 0; kk = 0; Cd = new double[nF][M]; nn = new double[nF]; pp = new double[nF]; java.util.Arrays.fill(pp, Double.NaN);
        P = new double[nF][M]; lo = new double[nF][M]; hi = new double[nF][M]; Yr = new double[nF][M][3]; Yi = new double[nF][M][3];
        pOn = Double.NaN; on = false;
    }

    // one live update. x: [channel][N] newest window (call every N/nP samples). bad: true if the window is noisy.
    public void step(float[][] x, boolean bad) {
        mt.coeffs(x, Yr, Yi);
        kk++; int g = (int) ((kk - 1) % nP);
        double[] Lb = {0, 0};
        if (!bad) for (int j = 0; j < nF; j++) if (band[j]) for (int s = 0; s < 2; s++) Lb[s] += kapF * (-3 * ld[s][j] - quad(Lr[s][j], Li[s][j], Yr[j], Yi[j]));
        double mx = Math.max(Lb[0], Lb[1]);
        double p0 = (pb[g][0] * A[0][0] + pb[g][1] * A[1][0]) * Math.exp(Lb[0] - mx), p1 = (pb[g][0] * A[0][1] + pb[g][1] * A[1][1]) * Math.exp(Lb[1] - mx);
        double sm = p0 + p1; p0 /= sm; p1 /= sm; pb[g][0] = p0; pb[g][1] = p1; pOn = p1;
        int s = p1 > p0 ? 2 : 1; double pm = Math.max(p0, p1);
        boolean sw = cur == 0 || (s != cur && pm > pSw); if (sw) cur = s;
        double l8 = Math.pow(lam, 1.0 / nP);
        for (int j = 0; j < nF; j++) {
            if (nn[j] == 0 || (sw && band[j])) { int k = band[j] ? cur - 1 : 0; for (int c = 0; c < M; c++) Cd[j][c] = prior * nP * Qd[k][j][c]; nn[j] = prior * nP; }
            if (!bad) {
                for (int c = 0; c < M; c++) { double a = 0; for (int k = 0; k < 3; k++) a += sq(Yr[j][c][k]) + sq(Yi[j][c][k]); Cd[j][c] = l8 * Cd[j][c] + a / 3; }
                nn[j] = l8 * nn[j] + 1;
            }
            double v = 6 * kap * nn[j], ql = v / whq(1.96, v), qh = v / whq(-1.96, v);
            for (int c = 0; c < M; c++) { P[j][c] = 2 * Cd[j][c] / nn[j] / fs; lo[j][c] = P[j][c] * ql; hi[j][c] = P[j][c] * qh; }
            if (!band[j] || bad) continue;
            double ss = 0;
            for (int k = 0; k < 3; k++) {
                double re = 0, im = 0;
                for (int c = 0; c < M; c++) { re += wr[j][c] * Yr[j][c][k] + wi[j][c] * Yi[j][c][k]; im += wr[j][c] * Yi[j][c][k] - wi[j][c] * Yr[j][c][k]; }
                ss += sq(vn[j] * re) + sq(vn[j] * im);
            }
            ss /= 3; double X = 6 * ss / vn[j];
            double[] L = ci(X);
            double fl = 6.0 * nCal / whq(1.96, 6.0 * nCal), fh = 6.0 * nCal / whq(-1.96, 6.0 * nCal);
            boolean act = cur == 2 || p1 > .1 || X > cix0;
            double ap = 0;
            if (act) {
                double pv = Double.isNaN(pp[j]) ? ev[j] : pp[j];
                double evt = dd * pv + (1 - dd) * Math.max(ss - vn[j], 0), gk = evt / (evt + vn[j]);
                ap = gk * gk * ss + gk * vn[j]; pp[j] = ap;
            } else pp[j] = Double.NaN;
            for (int c = 0; c < M; c++) {
                double q1 = Qd[0][j][c], a2 = sq(ur[j][c]) + sq(ui[j][c]);
                double bl = 2 * q1 * fl / fs, sl = 2 * (q1 * fl + a2 * L[0] * vn[j] / 6) / fs, sh = 2 * (q1 * fh + a2 * L[1] * vn[j] / 6) / fs;
                if (act) {
                    double Pon = 2 * (q1 + a2 * ap) / fs, Poff = cur == 2 ? 2 * q1 / fs : P[j][c];
                    P[j][c] = (1 - p1) * Poff + p1 * Pon;
                    if (cur == 2 && p1 >= .9) { lo[j][c] = Math.min(sl, P[j][c]); hi[j][c] = Math.max(sh, P[j][c]); }
                    else { lo[j][c] = Math.min(Math.min(lo[j][c], sl), P[j][c]); hi[j][c] = Math.max(Math.max(hi[j][c], sh), P[j][c]); }
                    if (cur == 2 && L[0] == 0) { double a = 0; for (int k = 0; k < 3; k++) a += sq(Yr[j][c][k]) + sq(Yi[j][c][k]); lo[j][c] = Math.min(lo[j][c], .4152 * 2 * a / 3 / fs); }
                } else hi[j][c] = Math.max(hi[j][c], sh);
                if (cur == 1) lo[j][c] = Math.min(lo[j][c], bl);
            }
        }
        on = cur == 2;
    }

    // ---------- small numerical helpers ----------
    static double sq(double a) { return a * a; }

    static double whq(double u, double f) { double a = Math.max(0, 1 - 2 / (9 * f) + u * Math.sqrt(2 / (9 * f))); return f * a * a * a; }   // chi-square quantile (Wilson-Hilferty)

    static double[][] transitions(boolean[] lab) {
        double[][] T = {{5, 1}, {1, 5}};
        for (int w = 1; w < lab.length; w++) T[lab[w - 1] ? 1 : 0][lab[w] ? 1 : 0]++;
        for (double[] r : T) { double s = r[0] + r[1]; r[0] /= s; r[1] /= s; }
        return T;
    }

    static double[] fwdback(double[][] LL, double[][] A) {
        int W = LL.length; double[][] al = new double[W][2], be = new double[W][2], e = new double[W][2]; double[] p = {.5, .5};
        for (int w = 0; w < W; w++) {
            double mx = Math.max(LL[w][0], LL[w][1]); e[w][0] = Math.exp(LL[w][0] - mx); e[w][1] = Math.exp(LL[w][1] - mx);
            double a = (p[0] * A[0][0] + p[1] * A[1][0]) * e[w][0], b = (p[0] * A[0][1] + p[1] * A[1][1]) * e[w][1], s = a + b;
            p[0] = a / s; p[1] = b / s; al[w][0] = p[0]; al[w][1] = p[1];
        }
        be[W - 1][0] = 1; be[W - 1][1] = 1;
        for (int w = W - 2; w >= 0; w--) {
            double a = e[w + 1][0] * be[w + 1][0], b = e[w + 1][1] * be[w + 1][1];
            double x0 = A[0][0] * a + A[0][1] * b, x1 = A[1][0] * a + A[1][1] * b, s = x0 + x1; be[w][0] = x0 / s; be[w][1] = x1 / s;
        }
        double[] g = new double[W];
        for (int w = 0; w < W; w++) { double a = al[w][0] * be[w][0], b = al[w][1] * be[w][1]; g[w] = b / (a + b); }
        return g;
    }

    // Cholesky of a Hermitian positive definite matrix, Q = L L^H. Returns log det Q.
    static double chol(double[][] qr, double[][] qi, double[][] lr, double[][] li) {
        int n = qr.length; double ldet = 0;
        for (int i = 0; i < n; i++) { java.util.Arrays.fill(lr[i], 0); java.util.Arrays.fill(li[i], 0); }
        for (int j = 0; j < n; j++) {
            double d = qr[j][j]; for (int k = 0; k < j; k++) d -= sq(lr[j][k]) + sq(li[j][k]);
            if (!(d > 0)) throw new RuntimeException("Covariance not positive definite");
            double r = Math.sqrt(d); lr[j][j] = r; ldet += 2 * Math.log(r);
            for (int i = j + 1; i < n; i++) {
                double re = qr[i][j], im = qi[i][j];
                for (int k = 0; k < j; k++) { re -= lr[i][k] * lr[j][k] + li[i][k] * li[j][k]; im -= li[i][k] * lr[j][k] - lr[i][k] * li[j][k]; }
                lr[i][j] = re / r; li[i][j] = im / r;
            }
        }
        return ldet;
    }

    // sum over tapers of y_k^H Q^-1 y_k = sum |L^-1 y_k|^2
    static double quad(double[][] lr, double[][] li, double[][] yr, double[][] yi) {
        int n = lr.length, K = yr[0].length; double tot = 0; double[] er = new double[n], ei = new double[n];
        for (int k = 0; k < K; k++)
            for (int i = 0; i < n; i++) {
                double re = yr[i][k], im = yi[i][k];
                for (int q = 0; q < i; q++) { re -= lr[i][q] * er[q] - li[i][q] * ei[q]; im -= lr[i][q] * ei[q] + li[i][q] * er[q]; }
                er[i] = re / lr[i][i]; ei[i] = im / lr[i][i]; tot += sq(er[i]) + sq(ei[i]);
            }
        return tot;
    }

    // solve Q w = u given Q = L L^H
    static void cholSolve(double[][] lr, double[][] li, double[] ur, double[] ui, double[] wr, double[] wi) {
        int n = lr.length; double[] er = new double[n], ei = new double[n];
        for (int i = 0; i < n; i++) {
            double re = ur[i], im = ui[i];
            for (int q = 0; q < i; q++) { re -= lr[i][q] * er[q] - li[i][q] * ei[q]; im -= lr[i][q] * ei[q] + li[i][q] * er[q]; }
            er[i] = re / lr[i][i]; ei[i] = im / lr[i][i];
        }
        for (int i = n - 1; i >= 0; i--) {
            double re = er[i], im = ei[i];
            for (int q = i + 1; q < n; q++) { re -= lr[q][i] * wr[q] + li[q][i] * wi[q]; im -= lr[q][i] * wi[q] - li[q][i] * wr[q]; }
            wr[i] = re / lr[i][i]; wi[i] = im / lr[i][i];
        }
    }

    // largest eigenvalue and its eigenvector of a Hermitian matrix, by Jacobi rotations on the equivalent real symmetric matrix
    static double topEig(double[][] dr, double[][] di, double[] ur, double[] ui) {
        int n = dr.length, m = 2 * n; double[][] a = new double[m][m], v = new double[m][m];
        for (int p = 0; p < n; p++) for (int q = 0; q < n; q++) {
            double r = .5 * (dr[p][q] + dr[q][p]), i = .5 * (di[p][q] - di[q][p]);
            a[p][q] = r; a[p + n][q + n] = r; a[p][q + n] = -i; a[p + n][q] = i;
        }
        for (int i = 0; i < m; i++) v[i][i] = 1;
        for (int sweep = 0; sweep < 60; sweep++) {
            double off = 0; for (int p = 0; p < m; p++) for (int q = p + 1; q < m; q++) off += a[p][q] * a[p][q];
            double dg = 0; for (int p = 0; p < m; p++) dg += a[p][p] * a[p][p];
            if (off <= 1e-28 * dg || off == 0) break;
            for (int p = 0; p < m; p++) for (int q = p + 1; q < m; q++) {
                if (a[p][q] == 0) continue;
                double th = (a[q][q] - a[p][p]) / (2 * a[p][q]), t = Math.signum(th) / (Math.abs(th) + Math.sqrt(th * th + 1)); if (th == 0) t = 1;
                double c = 1 / Math.sqrt(t * t + 1), s = t * c;
                for (int k = 0; k < m; k++) { double x = a[k][p], y = a[k][q]; a[k][p] = c * x - s * y; a[k][q] = s * x + c * y; }
                for (int k = 0; k < m; k++) { double x = a[p][k], y = a[q][k]; a[p][k] = c * x - s * y; a[q][k] = s * x + c * y; }
                for (int k = 0; k < m; k++) { double x = v[k][p], y = v[k][q]; v[k][p] = c * x - s * y; v[k][q] = s * x + c * y; }
            }
        }
        int b = 0; for (int i = 1; i < m; i++) if (a[i][i] > a[b][b]) b = i;
        double nr = 0; for (int p = 0; p < n; p++) { ur[p] = v[p][b]; ui[p] = v[p + n][b]; nr += sq(ur[p]) + sq(ui[p]); }
        nr = Math.sqrt(nr); for (int p = 0; p < n; p++) { ur[p] /= nr; ui[p] /= nr; }
        return a[b][b];
    }

    // independent windows per update for a fading average of overlapping multitaper windows (ewma_kappa.m)
    static double ewmaKappa(double[][] tp, double lam, double step, int nP) {
        int K = tp.length, N = tp[0].length; double[] rho = new double[401];
        for (int i = 0; i < nP; i++) {
            int s = (int) Math.round(step * i); double a = 0;
            for (int k = 0; k < K; k++) for (int l = 0; l < K; l++) { double c = 0; for (int t = 0; t + s < N; t++) c += tp[k][t] * tp[l][t + s]; a += c * c; }
            rho[i] = a / K;
        }
        double l8 = Math.pow(lam, 1.0 / nP), sw = 0, q = 0; double[] w = new double[401];
        for (int i = 0; i <= 400; i++) { w[i] = Math.pow(l8, i); sw += w[i]; }
        for (int i = 0; i <= 400; i++) for (int j = Math.max(0, i - nP + 1); j <= Math.min(400, i + nP - 1); j++) q += w[i] * w[j] * rho[Math.abs(i - j)];
        return sw / q;
    }

    // ---------- DPSS tapers: eigenvectors of the standard tridiagonal matrix, by bisection and inverse iteration ----------
    public static double[][] dpss(int N, double TW, int K) {
        double[] d = new double[N], e = new double[N]; double cw = Math.cos(2 * Math.PI * TW / N);
        for (int i = 0; i < N; i++) { d[i] = sq((N - 1 - 2.0 * i) / 2) * cw; e[i] = i == 0 ? 0 : i * (double) (N - i) / 2; }
        double bound = 0; for (int i = 0; i < N; i++) bound = Math.max(bound, Math.abs(d[i]) + e[i] + (i + 1 < N ? e[i + 1] : 0));
        double[][] out = new double[K][N];
        for (int k = 0; k < K; k++) {
            double a = -bound, b = bound;                      // k-th largest eigenvalue: N-1-k eigenvalues lie below it
            for (int it = 0; it < 200 && b - a > 1e-14 * bound; it++) { double mid = .5 * (a + b); if (countBelow(d, e, mid) <= N - 1 - k) a = mid; else b = mid; }
            double mu = .5 * (a + b); double[] x = new double[N];
            for (int i = 0; i < N; i++) x[i] = 1 + Math.sin(1.7 * i + k) * .5;
            for (int it = 0; it < 4; it++) {
                triSolve(d, e, mu, x);
                for (int p = 0; p < k; p++) { double dot = 0; for (int i = 0; i < N; i++) dot += x[i] * out[p][i]; for (int i = 0; i < N; i++) x[i] -= dot * out[p][i]; }
                double nr = 0; for (int i = 0; i < N; i++) nr += x[i] * x[i]; nr = Math.sqrt(nr); for (int i = 0; i < N; i++) x[i] /= nr;
            }
            double s = 0; for (int i = 0; i < N; i++) s += k % 2 == 0 ? x[i] : (i < N / 2 ? x[i] : 0);
            if (s < 0) for (int i = 0; i < N; i++) x[i] = -x[i];
            out[k] = x;
        }
        return out;
    }

    static int countBelow(double[] d, double[] e, double x) {
        int c = 0; double q = 1;
        for (int i = 0; i < d.length; i++) {
            q = d[i] - x - (i == 0 ? 0 : e[i] * e[i] / q);
            if (q == 0) q = 1e-300;
            if (q < 0) c++;
        }
        return c;
    }

    // solve (T - mu I) x = b in place, tridiagonal with partial pivoting
    static void triSolve(double[] d0, double[] e, double mu, double[] b) {
        int n = d0.length; double[] dl = new double[n], d = new double[n], du = new double[n], du2 = new double[n];
        for (int i = 0; i < n; i++) { d[i] = d0[i] - mu; if (i + 1 < n) { dl[i] = e[i + 1]; du[i] = e[i + 1]; } }
        for (int i = 0; i < n - 1; i++) {
            if (Math.abs(d[i]) >= Math.abs(dl[i])) {
                if (d[i] == 0) d[i] = 1e-300;
                double fct = dl[i] / d[i]; d[i + 1] -= fct * du[i]; b[i + 1] -= fct * b[i]; du2[i] = 0;
            } else {
                double fct = d[i] / dl[i]; d[i] = dl[i]; double tmp = d[i + 1]; d[i + 1] = du[i] - fct * tmp;
                if (i < n - 2) { du2[i] = du[i + 1]; du[i + 1] = -fct * du[i + 1]; }
                du[i] = tmp; double t = b[i]; b[i] = b[i + 1]; b[i + 1] = t - fct * b[i + 1];
            }
        }
        if (d[n - 1] == 0) d[n - 1] = 1e-300;
        b[n - 1] /= d[n - 1];
        if (n > 1) b[n - 2] = (b[n - 2] - du[n - 2] * b[n - 1]) / d[n - 2];
        for (int i = n - 3; i >= 0; i--) b[i] = (b[i] - du[i] * b[i + 1] - du2[i] * b[i + 2]) / d[i];
    }

    // ---------- 95% confidence limits for the noncentrality of a noncentral chi-square with 6 degrees of freedom ----------
    static double[] cix, cilo, cihi; static double cix0, ciMaxLam = 2e4;

    // P(X <= x) for X ~ noncentral chi-square(6, lam). Identity: equals P(Nx - Nl >= 3) with Nx ~ Poisson(x/2), Nl ~ Poisson(lam/2).
    static double ncx2cdf6(double x, double lam) {
        if (x <= 0) return 0;
        double a = x / 2, b = lam / 2;
        int a0 = (int) Math.max(0, Math.floor(a - 9 * Math.sqrt(a) - 25)), a1 = (int) Math.ceil(a + 9 * Math.sqrt(a) + 25);
        double[] S = new double[a1 - a0 + 2]; double la = Math.log(a);
        for (int m = a1; m >= a0; m--) S[m - a0] = S[m - a0 + 1] + Math.exp(m * la - a - lgamma(m + 1.0));   // S[m-a0] = P(Nx >= m) within the window
        if (b == 0) return surv(S, a0, a1, 3);
        int b0 = (int) Math.max(0, Math.floor(b - 9 * Math.sqrt(b) - 25)), b1 = (int) Math.ceil(b + 9 * Math.sqrt(b) + 25); double lb = Math.log(b), tot = 0;
        for (int i = b0; i <= b1; i++) { double sv = surv(S, a0, a1, i + 3); if (sv == 0) break; tot += Math.exp(i * lb - b - lgamma(i + 1.0)) * sv; }
        return tot;
    }

    static double surv(double[] S, int a0, int a1, int m) { return m <= a0 ? Math.min(1, S[0]) : m > a1 ? 0 : S[m - a0]; }

    static double lgamma(double x) {   // Lanczos approximation, x > 0
        double[] c = {76.18009172947146, -86.50532032941677, 24.01409824083091, -1.231739572450155, .1208650973866179e-2, -.5395239384953e-5};
        double y = x, t = x + 5.5; t -= (x + .5) * Math.log(t); double s = 1.000000000190015;
        for (int j = 0; j < 6; j++) s += c[j] / ++y;
        return -t + Math.log(2.5066282746310005 * s / x);
    }

    static double solveLam(double x, double target) {   // cdf falls as lam grows
        double a = 0, b = ciMaxLam * 1.2;
        if (ncx2cdf6(x, 0) <= target) return 0;
        for (int it = 0; it < 44; it++) { double mid = .5 * (a + b); if (ncx2cdf6(x, mid) > target) a = mid; else b = mid; }
        return .5 * (a + b);
    }

    static synchronized void ciTable() {
        if (cix != null) return;
        double a = 0, b = 3 * ciMaxLam;                                       // largest x on the grid: the 2.5% point at lam = 2e4
        for (int it = 0; it < 60; it++) { double mid = .5 * (a + b); if (ncx2cdf6(mid, ciMaxLam) < .025) a = mid; else b = mid; }
        double xmax = .5 * (a + b); int n = 900;   // same grid as ncx2_ci_table.m
        double[] x = new double[n + 1], l = new double[n + 1], h = new double[n + 1];
        for (int i = 1; i <= n; i++) {
            x[i] = Math.pow(10, -1 + (Math.log10(xmax) + 1) * (i - 1) / (n - 1));
            h[i] = solveLam(x[i], .025); l[i] = Math.min(solveLam(x[i], .975), ciMaxLam);
        }
        a = 0; b = 100; for (int it = 0; it < 60; it++) { double mid = .5 * (a + b); if (ncx2cdf6(mid, 0) < .975) a = mid; else b = mid; }
        cix0 = .5 * (a + b); cilo = l; cihi = h; cix = x;
    }

    static double[] ci(double X) {
        double x = Math.min(X, cix[cix.length - 1]); int a = 0, b = cix.length - 1;
        while (b - a > 1) { int mid = (a + b) / 2; if (cix[mid] <= x) a = mid; else b = mid; }
        double t = (x - cix[a]) / (cix[b] - cix[a]);
        return new double[] {cilo[a] + t * (cilo[b] - cilo[a]), cihi[a] + t * (cihi[b] - cihi[a])};
    }
}
