// Checks the Java port (SSModel.java) against reference output written by eqjava.m. Usage: java TestSS <folder with the .bin files>
import java.io.*; import java.nio.*; import java.nio.file.*;
public class TestSS {
    static double[] rd(String p) throws IOException { byte[] b = Files.readAllBytes(Paths.get(p)); double[] d = new double[b.length / 8]; ByteBuffer.wrap(b).order(ByteOrder.BIG_ENDIAN).asDoubleBuffer().get(d); return d; }
    static float[][] cols(double[] v, int rows, int[] ch) { float[][] x = new float[ch.length][rows]; for (int c = 0; c < ch.length; c++) for (int i = 0; i < rows; i++) x[c][i] = (float) v[ch[c] * rows + i]; return x; }
    public static void main(String[] a) throws IOException {
        SSModel.ratioInit = false;   // the MATLAB reference uses the V6 sorting rule
        String d = a[0] + "/"; int fs = 250, Tc = 60000, T = 40000;
        double[] xc = rd(d + "xc.bin"), x = rd(d + "x.bin"), H = rd(d + "H.bin"), cu = rd(d + "cue.bin"), tp = rd(d + "dpss500.bin");
        boolean[] cue = new boolean[Tc]; for (int i = 0; i < Tc; i++) cue[i] = cu[i] > .5;
        double[][] t = SSModel.dpss(500, 2, 3); double e = 0;
        for (int k = 0; k < 3; k++) { double s = 0; for (int i = 0; i < 500; i++) s += t[k][i] * tp[k * 500 + i]; s = Math.signum(s); for (int i = 0; i < 500; i++) e = Math.max(e, Math.abs(s * t[k][i] - tp[k * 500 + i])); }
        System.out.printf("DPSS tapers, largest difference from MATLAB: %.2g%n", e);
        int[][] chs = {{0,1,2,3,4,5,6,7}, {5}, {0,1,2,3,4,5,6,7}, {0,1,2,3,4,5,6,7}, {2,5}}; double[] wins = {2, 2, 2, 1, 1}; boolean[] cued = {false, false, true, false, true};
        boolean ok = e < 1e-8;
        for (int c = 0; c < 5; c++) {
            long t0 = System.nanoTime();
            SSModel m = SSModel.fit(cols(xc, Tc, chs[c]), fs, 7.5, 13.5, null, wins[c], cued[c] ? cue : null);
            double fitMs = (System.nanoTime() - t0) / 1e6;
            float[][] X = cols(x, T, chs[c]); double[] ref = rd(d + "ref" + (c + 1) + ".bin"); int nF = m.nF, nc = 2 + 3 * nF, M = chs[c].length, r = 0;
            double eP = 0, eB = 0, ePon = 0; int dOn = 0; float[][] w = new float[M][m.N]; long ts = 0;
            for (int i = 0; i + 1 < H.length; i++) {
                int end = (int) H[i + 1]; if (end < m.N) continue;
                for (int q = 0; q < M; q++) System.arraycopy(X[q], end - m.N, w[q], 0, m.N);
                long t1 = System.nanoTime(); m.step(w, false); ts += System.nanoTime() - t1;
                ePon = Math.max(ePon, Math.abs(m.pOn - ref[r * nc])); if ((m.on ? 1 : 0) != (int) ref[r * nc + 1]) dOn++;
                for (int j = 0; j < nF; j++) {
                    eP = Math.max(eP, Math.abs(m.P[j][M - 1] / ref[r * nc + 2 + j] - 1));
                    eB = Math.max(eB, Math.max(Math.abs(m.lo[j][M - 1] / ref[r * nc + 2 + nF + j] - 1), Math.abs(m.hi[j][M - 1] / ref[r * nc + 2 + 2 * nF + j] - 1)));
                }
                r++;
            }
            boolean pass = r == ref.length / nc && eP < 1e-3 && eB < 2e-2 && ePon < 1e-3 && dOn == 0; ok &= pass;
            System.out.printf("case %d (%d ch, %.0f-s windows, %s): %d steps, nCal %d, kap %.6f | P(on) diff %.2g, on/off differs in %d steps, power rel diff %.2g, band rel diff %.2g | fit %.0f ms, step %.3f ms | %s%n",
                c + 1, M, wins[c], cued[c] ? "cued" : "uncued", r, m.nCal, m.kap, ePon, dOn, eP, eB, fitMs, ts / 1e6 / r, pass ? "PASS" : "FAIL");
        }
        System.out.println(ok ? "ALL PASS" : "SOME FAILED");
    }
}
