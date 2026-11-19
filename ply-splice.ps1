<#
.SYNOPSIS
  Generates ply splice cut files (DXF, R12, inches) for a rectangular composite panel skin.

.DESCRIPTION
  The panel is drawn with -PanelLength horizontal (X, the panel "width" in the window) and
  -PanelWidth vertical (Y, the panel "height" in the window), exactly as given (never swapped).
  The ply angle is measured from 0 deg = vertical, positive = counterclockwise.
  Prepreg strips of the full roll width are patterned across the panel starting at the
  left / bottom-left corner; each strip clipped to the panel is one splice (butt splices,
  exact to dimension, no overlap, no trim allowance).

  Outputs (in -OutDir):
    With -Plies (several plies, combined):
      Panel<L>x<W>_Roll<R>_AllPlies.dxf  every ply stacked: panel, roll nest, then each splice
      Panel<L>x<W>_Roll<R>_Preview.html  panel and roll nest for every ply
    With -Angle/-Ply (one ply):
      Ply<N>_<angle>deg_All.dxf, Ply<N>_<angle>deg_Preview.html

  Layers:  CUT (outlines), PEN (labels + fiber arrows), REF (roll edges / titles, not for cutting)

.EXAMPLE
  .\ply-splice.ps1 -PanelLength 58.5 -PanelWidth 44 -RollWidth 20 -Plies "1:0,2:60,3:-60"
  .\ply-splice.ps1 -PanelLength 96 -PanelWidth 48 -RollWidth 20 -Angle 72 -Ply 2
#>
param(
    [Parameter(Mandatory = $true)][double]$PanelLength,   # horizontal edge (in) - "width" in the window
    [Parameter(Mandatory = $true)][double]$PanelWidth,    # vertical edge (in) - "height" in the window
    [Parameter(Mandatory = $true)][double]$RollWidth,     # prepreg roll width (in)
    [string]$Plies = '',                                  # several plies: "ply:angle,ply:angle,..."
    [Nullable[double]]$Angle = $null,                     # one ply: deg from 0 deg vertical, CCW positive
    [string]$Ply = '',                                    # one ply: number / name, e.g. 2
    [string]$OutDir = '',                                 # default: .\out next to this script
    [double]$TextHeight = 1.0,                            # max label text height (in)
    [double]$NestGap = 1.0,                               # min clearance between templates on the roll (in)
    [string]$CutLayer = 'CUT',
    [string]$PenLayer = 'PEN'
)

$ErrorActionPreference = 'Stop'
if ($PanelLength -le 0 -or $PanelWidth -le 0 -or $RollWidth -le 0) { throw 'Dimensions must be positive.' }

$src = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

public class Pt { public double X, Y; public Pt(double x, double y) { X = x; Y = y; } }

public class Ent {
    public string Kind;          // POLY, LINE, TEXT, INSERT
    public string Layer;
    public List<Pt> Pts = new List<Pt>();   // INSERT: [insertion point, bbox min, bbox max]
    public double H, Rot;
    public string Text;          // TEXT: the text; INSERT: block name
    public List<Ent> Block;      // INSERT: block contents, relative to the insertion point
}

public static class PlySplicer
{
    static readonly CultureInfo IC = CultureInfo.InvariantCulture;
    static StringBuilder Log = new StringBuilder();

    // ---------- geometry ----------
    static double Area(List<Pt> p) {
        double a = 0;
        for (int i = 0; i < p.Count; i++) { Pt u = p[i], v = p[(i + 1) % p.Count]; a += u.X * v.Y - v.X * u.Y; }
        return a / 2;
    }
    static double Dist(Pt a, Pt b) { double dx = a.X - b.X, dy = a.Y - b.Y; return Math.Sqrt(dx * dx + dy * dy); }

    static List<Pt> Clean(List<Pt> p) {
        var r = new List<Pt>();
        foreach (var q in p) if (r.Count == 0 || Dist(r[r.Count - 1], q) > 1e-7) r.Add(q);
        if (r.Count > 1 && Dist(r[0], r[r.Count - 1]) < 1e-7) r.RemoveAt(r.Count - 1);
        bool changed = true;
        while (changed && r.Count > 3) {
            changed = false;
            for (int i = 0; i < r.Count; i++) {
                Pt a = r[(i - 1 + r.Count) % r.Count], b = r[i], c = r[(i + 1) % r.Count];
                double cr = (b.X - a.X) * (c.Y - a.Y) - (b.Y - a.Y) * (c.X - a.X);
                if (Math.Abs(cr) < 1e-9) { r.RemoveAt(i); changed = true; break; }
            }
        }
        if (Area(r) < 0) r.Reverse();
        return r;
    }

    // keep the side where n.p >= c (keepGreater) or n.p <= c
    static List<Pt> ClipHalf(List<Pt> poly, double nx, double ny, double c, bool keepGreater) {
        var o = new List<Pt>();
        double s = keepGreater ? 1 : -1;
        for (int i = 0; i < poly.Count; i++) {
            Pt a = poly[i], b = poly[(i + 1) % poly.Count];
            double da = s * (nx * a.X + ny * a.Y - c), db = s * (nx * b.X + ny * b.Y - c);
            if (da >= -1e-12) o.Add(a);
            if ((da > 1e-12 && db < -1e-12) || (da < -1e-12 && db > 1e-12)) {
                double t = da / (da - db);
                o.Add(new Pt(a.X + t * (b.X - a.X), a.Y + t * (b.Y - a.Y)));
            }
        }
        return o;
    }

    static Pt RotP(Pt p, double deg) {
        double r = deg * Math.PI / 180, c = Math.Cos(r), s = Math.Sin(r);
        return new Pt(p.X * c - p.Y * s, p.X * s + p.Y * c);
    }
    static List<Pt> RotL(List<Pt> p, double deg) { return p.Select(q => RotP(q, deg)).ToList(); }
    static List<Pt> Move(List<Pt> p, double dx, double dy) { return p.Select(q => new Pt(q.X + dx, q.Y + dy)).ToList(); }
    static double[] Box(List<Pt> p) { return new double[] { p.Min(q => q.X), p.Min(q => q.Y), p.Max(q => q.X), p.Max(q => q.Y) }; }

    static bool Inside(List<Pt> p, double x, double y) {
        for (int i = 0; i < p.Count; i++) {
            Pt a = p[i], b = p[(i + 1) % p.Count];
            if ((b.X - a.X) * (y - a.Y) - (b.Y - a.Y) * (x - a.X) < -1e-9) return false;
        }
        return true;
    }

    // ---------- entities ----------
    static Ent Poly(string layer, List<Pt> p) { var e = new Ent(); e.Kind = "POLY"; e.Layer = layer; e.Pts = p; return e; }
    static Ent Line(string layer, double x1, double y1, double x2, double y2) {
        var e = new Ent(); e.Kind = "LINE"; e.Layer = layer; e.Pts = new List<Pt> { new Pt(x1, y1), new Pt(x2, y2) }; return e;
    }
    static Ent Text(string layer, double x, double y, double h, double rot, string t) {
        var e = new Ent(); e.Kind = "TEXT"; e.Layer = layer; e.Pts = new List<Pt> { new Pt(x, y) }; e.H = h; e.Rot = rot; e.Text = t; return e;
    }
    static List<Ent> RotEnts(List<Ent> ents, double deg) {
        var r = new List<Ent>();
        foreach (var e in ents) {
            var n = new Ent(); n.Kind = e.Kind; n.Layer = e.Layer; n.H = e.H; n.Rot = e.Rot + deg; n.Text = e.Text;
            n.Pts = RotL(e.Pts, deg); r.Add(n);
        }
        return r;
    }
    static List<Ent> MoveEnts(List<Ent> ents, double dx, double dy) {
        var r = new List<Ent>();
        foreach (var e in ents) {
            var n = new Ent(); n.Kind = e.Kind; n.Layer = e.Layer; n.H = e.H; n.Rot = e.Rot; n.Text = e.Text; n.Block = e.Block;
            n.Pts = Move(e.Pts, dx, dy); r.Add(n);
        }
        return r;
    }
    static string Visible(string s) { return s.Replace("%%d", "Â°"); }
    static string Html(string s) { return s.Replace("&", "&amp;").Replace("<", "&lt;").Replace("%%d", "&#176;"); }   // ASCII-safe degree sign

    // Label block (2 text lines + fiber arrow), text horizontal in the polygon's frame.
    static List<Ent> MakeLabel(List<Pt> poly, string l1, string l2, double hMax, string layer, string who) {
        double[] b = Box(poly); double bw0 = b[2] - b[0], bh0 = b[3] - b[1];
        double A = Area(poly), cx = 0, cy = 0;
        for (int i = 0; i < poly.Count; i++) {
            Pt u = poly[i], v = poly[(i + 1) % poly.Count]; double cr = u.X * v.Y - v.X * u.Y;
            cx += (u.X + v.X) * cr; cy += (u.Y + v.Y) * cr;
        }
        cx /= 6 * A; cy /= 6 * A;
        int nch = Math.Max(Visible(l1).Length, Visible(l2).Length);
        double step = Math.Max(Math.Min(bw0, bh0) / 30.0, 0.02);
        var cands = new List<Pt>();
        cands.Add(new Pt(cx, cy));
        for (double x = b[0]; x <= b[2]; x += step)
            for (double y = b[1]; y <= b[3]; y += step)
                if (Inside(poly, x, y)) cands.Add(new Pt(x, y));
        double fx = cx, fy = cy;
        cands = cands.OrderBy(q => (q.X - fx) * (q.X - fx) + (q.Y - fy) * (q.Y - fy)).ToList();

        double hUse = -1; Pt at = new Pt(cx, cy);
        for (double h = hMax; h >= 0.1 && hUse < 0; h *= 0.92) {
            double hw = nch * 0.8 * h / 2 + 0.25 * h, hh = 3.8 * h / 2 + 0.25 * h;
            if (2 * hw > bw0 || 2 * hh > bh0) continue;
            foreach (var c in cands) {
                if (Inside(poly, c.X - hw, c.Y - hh) && Inside(poly, c.X + hw, c.Y - hh) &&
                    Inside(poly, c.X + hw, c.Y + hh) && Inside(poly, c.X - hw, c.Y + hh)) { hUse = h; at = c; break; }
            }
        }
        if (hUse < 0) { hUse = 0.1; Log.AppendLine("  WARNING: label for " + who + " does not fully fit; placed at centroid at 0.1 in."); }

        double H = hUse, bw = nch * 0.8 * H, bh = 3.8 * H;
        double top = at.Y + bh / 2, bot = at.Y - bh / 2;
        var r = new List<Ent>();
        r.Add(Text(layer, at.X, top - H, H, 0, l1));
        r.Add(Text(layer, at.X, top - 2.6 * H, H, 0, l2));
        double ay = bot + 0.35 * H, x1 = at.X - bw / 2, x2 = at.X + bw / 2;
        r.Add(Line(layer, x1, ay, x2, ay));
        r.Add(Line(layer, x2, ay, x2 - 0.6 * H, ay + 0.3 * H));
        r.Add(Line(layer, x2, ay, x2 - 0.6 * H, ay - 0.3 * H));
        return r;
    }

    // ---------- roll nesting (1-D sliding, convex parts, 0/180 deg only) ----------
    static double XAt(List<Pt> p, double y, bool wantMax) {
        double best = wantMax ? double.NegativeInfinity : double.PositiveInfinity;
        for (int i = 0; i < p.Count; i++) {
            Pt a = p[i], b = p[(i + 1) % p.Count];
            double lo = Math.Min(a.Y, b.Y) - 1e-9, hi = Math.Max(a.Y, b.Y) + 1e-9;
            if (y < lo || y > hi) continue;
            if (Math.Abs(b.Y - a.Y) < 1e-12) {
                best = wantMax ? Math.Max(best, Math.Max(a.X, b.X)) : Math.Min(best, Math.Min(a.X, b.X));
            } else {
                double t = Math.Max(0, Math.Min(1, (y - a.Y) / (b.Y - a.Y)));
                double x = a.X + t * (b.X - a.X);
                best = wantMax ? Math.Max(best, x) : Math.Min(best, x);
            }
        }
        return best;
    }
    static double OverlapShift(List<Pt> P, List<Pt> Q) {
        var bp = Box(P); var bq = Box(Q);
        double ylo = Math.Max(bp[1], bq[1]), yhi = Math.Min(bp[3], bq[3]);
        if (yhi - ylo < 1e-9) return double.NegativeInfinity;
        var ys = new List<double> { ylo, yhi };
        foreach (var v in P) if (v.Y > ylo && v.Y < yhi) ys.Add(v.Y);
        foreach (var v in Q) if (v.Y > ylo && v.Y < yhi) ys.Add(v.Y);
        double s = double.NegativeInfinity;
        foreach (var y in ys) s = Math.Max(s, XAt(P, y, true) - XAt(Q, y, false));
        return s;
    }
    static double SegDist(Pt p, Pt a, Pt b) {
        double dx = b.X - a.X, dy = b.Y - a.Y, L = dx * dx + dy * dy;
        double t = L < 1e-18 ? 0 : Math.Max(0, Math.Min(1, ((p.X - a.X) * dx + (p.Y - a.Y) * dy) / L));
        return Dist(p, new Pt(a.X + t * dx, a.Y + t * dy));
    }
    static double PolyDist(List<Pt> P, List<Pt> Q) {
        double d = double.PositiveInfinity;
        for (int i = 0; i < P.Count; i++) foreach (var q in Q) d = Math.Min(d, SegDist(q, P[i], P[(i + 1) % P.Count]));
        for (int i = 0; i < Q.Count; i++) foreach (var p in P) d = Math.Min(d, SegDist(p, Q[i], Q[(i + 1) % Q.Count]));
        return d;
    }
    static double PlaceShift(List<List<Pt>> placed, List<Pt> Q, double gap) {
        double s = 0;
        foreach (var P in placed) s = Math.Max(s, OverlapShift(P, Q));
        if (gap > 0) foreach (var P in placed) {
            if (PolyDist(P, Move(Q, s, 0)) >= gap - 1e-7) continue;
            double lo = s, hi = Math.Max(s, Box(P)[2] - Box(Q)[0] + gap + 1);
            for (int it = 0; it < 60; it++) {
                double mid = (lo + hi) / 2;
                if (PolyDist(P, Move(Q, mid, 0)) >= gap) hi = mid; else lo = mid;
            }
            s = hi;
        }
        return s;
    }
    static List<List<Pt>> Options(List<Pt> p, double roll) {
        var res = new List<List<Pt>>(); var seen = new List<string>();
        for (int rot = 0; rot <= 180; rot += 180) {
            var q = rot == 0 ? p : p.Select(v => new Pt(-v.X, roll - v.Y)).ToList();
            q = Move(q, -Box(q)[0], 0);
            var bq = Box(q);
            foreach (var dy in new double[] { 0, -bq[1], roll - bq[3] }) {
                string key = rot + ":" + Math.Round(bq[1] + dy, 6).ToString(IC);
                if (seen.Contains(key)) continue;
                seen.Add(key); res.Add(Move(q, 0, dy));
            }
        }
        return res;
    }
    static void Perms(List<int> cur, List<int> rest, List<List<int>> outp) {
        if (rest.Count == 0) { outp.Add(new List<int>(cur)); return; }
        for (int i = 0; i < rest.Count; i++) {
            int v = rest[i]; cur.Add(v); rest.RemoveAt(i);
            Perms(cur, rest, outp);
            rest.Insert(i, v); cur.RemoveAt(cur.Count - 1);
        }
    }
    public static bool RequirePair = false;   // force first and last (corner) splices next to each other in the nest

    static void Dfs(List<List<List<Pt>>> opts, double gap, List<List<Pt>> placed, List<int> ord, List<int> rest, double len,
                    List<List<Pt>>[] bestRef, List<int>[] bestOrd, double[] bestLen) {
        if (len >= bestLen[0] - 1e-9) return;
        if (rest.Count == 0) {
            if (RequirePair && ord.Count > 1 && Math.Abs(ord.IndexOf(0) - ord.IndexOf(ord.Count - 1)) != 1) return;
            bestLen[0] = len; bestRef[0] = new List<List<Pt>>(placed); bestOrd[0] = new List<int>(ord); return; }
        for (int i = 0; i < rest.Count; i++) {
            int idx = rest[i];
            foreach (var o in opts[idx]) {
                double s = PlaceShift(placed, o, gap), nl = Math.Max(len, s + Box(o)[2]);
                if (nl >= bestLen[0] - 1e-9) continue;
                placed.Add(Move(o, s, 0)); ord.Add(idx); rest.RemoveAt(i);
                Dfs(opts, gap, placed, ord, rest, nl, bestRef, bestOrd, bestLen);
                rest.Insert(i, idx); ord.RemoveAt(ord.Count - 1); placed.RemoveAt(placed.Count - 1);
            }
        }
    }

    static List<List<Pt>> Nest(List<List<Pt>> pieces, double roll, double gap, out List<int> order, out double length) {
        int n = pieces.Count;
        var opts = pieces.Select(p => Options(p, roll)).ToList();
        var orders = new List<List<int>>();
        if (n <= 7) Perms(new List<int>(), Enumerable.Range(0, n).ToList(), orders);
        List<List<Pt>> best = null; order = null; length = double.PositiveInfinity;

        if (n <= 6) {
            // exhaustive: every order x every orientation/edge option, with branch-and-bound
            var bestRef = new List<List<Pt>>[1]; var bestOrd = new List<int>[1]; var bestLen = new double[] { double.PositiveInfinity };
            Dfs(opts, gap, new List<List<Pt>>(), new List<int>(), Enumerable.Range(0, n).ToList(), 0, bestRef, bestOrd, bestLen);
            order = bestOrd[0]; length = bestLen[0]; return bestRef[0];
        }
        if (orders.Count > 0) {
            foreach (var ord in orders) {
                var placed = new List<List<Pt>>(); double len = 0;
                foreach (int idx in ord) {
                    List<Pt> bp = null; double bl = double.PositiveInfinity, bs = 0;
                    foreach (var o in opts[idx]) {
                        double s = PlaceShift(placed, o, gap), nl = Math.Max(len, s + Box(o)[2]);
                        if (nl < bl - 1e-9 || (Math.Abs(nl - bl) <= 1e-9 && s < bs)) { bl = nl; bs = s; bp = Move(o, s, 0); }
                    }
                    placed.Add(bp); len = bl;
                }
                if (len < length - 1e-9) { length = len; best = placed; order = ord; }
            }
        } else {
            // greedy for large counts
            var placed = new List<List<Pt>>(); var ordL = new List<int>(); var rest = Enumerable.Range(0, n).ToList(); double len = 0;
            while (rest.Count > 0) {
                int bi = -1; List<Pt> bp = null; double bl = double.PositiveInfinity;
                foreach (int idx in rest) foreach (var o in opts[idx]) {
                    double s = PlaceShift(placed, o, gap), nl = Math.Max(len, s + Box(o)[2]);
                    if (nl < bl - 1e-9) { bl = nl; bi = idx; bp = Move(o, s, 0); }
                }
                placed.Add(bp); ordL.Add(bi); rest.Remove(bi); len = bl;
            }
            best = placed; order = ordL; length = len;
        }
        return best;
    }

    // ---------- output ----------
    static string F(double v) { if (Math.Abs(v) < 1e-9) v = 0; return v.ToString("0.######", IC); }
    static void G(StringBuilder sb, int code, string val) { sb.Append(code.ToString().PadLeft(3)).Append("\r\n").Append(val).Append("\r\n"); }

    static void WriteDxf(string path, List<Ent> ents, string cutL, string penL) {
        var pts = ents.SelectMany(e => e.Pts).ToList(); var bx = Box(pts);
        var sb = new StringBuilder();
        G(sb, 0, "SECTION"); G(sb, 2, "HEADER");
        G(sb, 9, "$ACADVER"); G(sb, 1, "AC1009");
        G(sb, 9, "$INSUNITS"); G(sb, 70, "1");
        G(sb, 9, "$EXTMIN"); G(sb, 10, F(bx[0])); G(sb, 20, F(bx[1])); G(sb, 30, "0");
        G(sb, 9, "$EXTMAX"); G(sb, 10, F(bx[2])); G(sb, 20, F(bx[3])); G(sb, 30, "0");
        G(sb, 0, "ENDSEC");
        G(sb, 0, "SECTION"); G(sb, 2, "TABLES");
        G(sb, 0, "TABLE"); G(sb, 2, "LTYPE"); G(sb, 70, "1");
        G(sb, 0, "LTYPE"); G(sb, 2, "CONTINUOUS"); G(sb, 70, "0"); G(sb, 3, "Solid line"); G(sb, 72, "65"); G(sb, 73, "0"); G(sb, 40, "0.0");
        G(sb, 0, "ENDTAB");
        var layers = new string[] { cutL, penL, "REF" }; var colors = new int[] { 1, 3, 8 };   // CUT red, PEN bright green, REF grey
        G(sb, 0, "TABLE"); G(sb, 2, "LAYER"); G(sb, 70, layers.Length.ToString());
        for (int i = 0; i < layers.Length; i++) {
            G(sb, 0, "LAYER"); G(sb, 2, layers[i]); G(sb, 70, "0"); G(sb, 62, colors[i].ToString()); G(sb, 6, "CONTINUOUS");
        }
        G(sb, 0, "ENDTAB"); G(sb, 0, "ENDSEC");
        // blocks (one-piece panels): each INSERT gets a uniquely named block definition
        var used = new HashSet<string>(); var blockName = new Dictionary<Ent, string>();
        G(sb, 0, "SECTION"); G(sb, 2, "BLOCKS");
        foreach (var e in ents.Where(q => q.Kind == "INSERT")) {
            string nm = new string(e.Text.Select(ch => char.IsLetterOrDigit(ch) ? char.ToUpperInvariant(ch) : '_').ToArray());
            string un = nm; int k = 2; while (!used.Add(un)) un = nm + "_" + (k++);
            blockName[e] = un;
            G(sb, 0, "BLOCK"); G(sb, 8, "0"); G(sb, 2, un); G(sb, 70, "0"); G(sb, 10, "0"); G(sb, 20, "0"); G(sb, 30, "0"); G(sb, 3, un);
            foreach (var be in e.Block) WriteEnt(sb, be);
            G(sb, 0, "ENDBLK"); G(sb, 8, "0");
        }
        G(sb, 0, "ENDSEC");
        G(sb, 0, "SECTION"); G(sb, 2, "ENTITIES");
        foreach (var e in ents) {
            if (e.Kind == "INSERT") {
                G(sb, 0, "INSERT"); G(sb, 8, cutL); G(sb, 2, blockName[e]);
                G(sb, 10, F(e.Pts[0].X)); G(sb, 20, F(e.Pts[0].Y)); G(sb, 30, "0");
            } else WriteEnt(sb, e);
        }
        G(sb, 0, "ENDSEC"); G(sb, 0, "EOF");
        File.WriteAllText(path, sb.ToString(), Encoding.ASCII);
    }

    static void WriteEnt(StringBuilder sb, Ent e) {
        {
            if (e.Kind == "POLY") {
                G(sb, 0, "POLYLINE"); G(sb, 8, e.Layer); G(sb, 66, "1"); G(sb, 10, "0"); G(sb, 20, "0"); G(sb, 30, "0"); G(sb, 70, "1");
                foreach (var p in e.Pts) { G(sb, 0, "VERTEX"); G(sb, 8, e.Layer); G(sb, 10, F(p.X)); G(sb, 20, F(p.Y)); G(sb, 30, "0"); }
                G(sb, 0, "SEQEND"); G(sb, 8, e.Layer);
            } else if (e.Kind == "LINE") {
                G(sb, 0, "LINE"); G(sb, 8, e.Layer);
                G(sb, 10, F(e.Pts[0].X)); G(sb, 20, F(e.Pts[0].Y)); G(sb, 30, "0");
                G(sb, 11, F(e.Pts[1].X)); G(sb, 21, F(e.Pts[1].Y)); G(sb, 31, "0");
            } else {
                G(sb, 0, "TEXT"); G(sb, 8, e.Layer);
                G(sb, 10, F(e.Pts[0].X)); G(sb, 20, F(e.Pts[0].Y)); G(sb, 30, "0");
                G(sb, 40, F(e.H)); G(sb, 1, e.Text); G(sb, 50, F(((e.Rot % 360) + 360) % 360)); G(sb, 72, "1");
                G(sb, 11, F(e.Pts[0].X)); G(sb, 21, F(e.Pts[0].Y)); G(sb, 31, "0");
            }
        }
    }

    static string Svg(List<Ent> ents, string cutL) {
        var pts = ents.SelectMany(e => e.Pts).ToList(); var b = Box(pts); double pad = 2;
        double w = b[2] - b[0] + 2 * pad, h = b[3] - b[1] + 2 * pad, top = b[3] + pad;
        var sb = new StringBuilder();
        sb.Append("<svg xmlns='http://www.w3.org/2000/svg' viewBox='" + F(b[0] - pad) + " 0 " + F(w) + " " + F(h) + "' style='width:100%;max-height:70vh;background:#fff;border:1px solid #ccc'>");
        foreach (var e in ents) {
            string col = e.Layer == cutL ? "#c00" : (e.Layer == "REF" ? "#999" : "#00c000");
            if (e.Kind == "POLY") {
                sb.Append("<polygon fill='none' stroke='" + col + "' stroke-width='0.12' points='");
                foreach (var p in e.Pts) sb.Append(F(p.X) + "," + F(top - p.Y) + " ");
                sb.Append("'/>");
            } else if (e.Kind == "LINE") {
                sb.Append("<line stroke='" + col + "' stroke-width='0.08' x1='" + F(e.Pts[0].X) + "' y1='" + F(top - e.Pts[0].Y) + "' x2='" + F(e.Pts[1].X) + "' y2='" + F(top - e.Pts[1].Y) + "'/>");
            } else if (e.Kind == "TEXT") {
                double x = e.Pts[0].X, y = top - e.Pts[0].Y;
                sb.Append("<text fill='" + col + "' font-family='Arial' font-size='" + F(e.H) + "' text-anchor='middle' x='" + F(x) + "' y='" + F(y) + "' transform='rotate(" + F(-e.Rot) + " " + F(x) + " " + F(y) + ")'>" + Html(e.Text) + "</text>");
            }
        }
        sb.Append("</svg>");
        return sb.ToString();
    }

    // ---------- main ----------
    public static string Run(double L, double W, double roll, double ang, string ply, string outDir,
                             double textH, double gap, string cutL, string penL, bool write) {
        Log.Clear();
        Directory.CreateDirectory(outDir);
        double th = ang * Math.PI / 180;
        double nx = Math.Cos(th), ny = Math.Sin(th);                 // normal to fibre (fibre = (-sin, cos))
        if (nx < -1e-9 || (Math.Abs(nx) <= 1e-9 && ny < 0)) { nx = -nx; ny = -ny; }   // number left -> right
        var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
        double c0 = rect.Min(p => nx * p.X + ny * p.Y), c1 = rect.Max(p => nx * p.X + ny * p.Y);
        int count = (int)Math.Ceiling((c1 - c0) / roll - 1e-9);
        double extent = c1 - c0, excess = count * roll - extent;
        c0 -= excess / 2;                                             // centre the 20" bands -> symmetric layout

        double phi = 90 + ang;                                        // fibre direction, made readable
        while (phi > 90) phi -= 180; while (phi <= -90) phi += 180;
        Pt nf = RotP(new Pt(nx, ny), -phi);

        string angTxt = (ang > 0 ? "+" : "") + ang.ToString("0.##", IC);
        string l1 = "Ply " + ply + " (" + angTxt + "%%d)";
        string fbase = Path.Combine(outDir, "Ply" + ply + "_" + angTxt + "deg");

        Log.AppendLine("Panel " + F(W) + " x " + F(L) + " in, roll " + F(roll) + " in, Ply " + ply + " at " + angTxt + " deg (0 deg = vertical, CCW +)");
        Log.AppendLine("Panel width across fibres = " + extent.ToString("0.000", IC) + " in -> " + count + " x " + F(roll) + " in bands = " +
                       F(count * roll) + " in; pattern centred, " + (excess / 2).ToString("0.000", IC) + " in of each end band falls off the panel");

        var panelEnts = new List<Ent>();
        var flats = new List<List<Pt>>(); var names = new List<string>();
        var html = new StringBuilder(); var splHtml = new StringBuilder();
        var rowsInPanel = new List<List<Ent>>(); var rowsHoriz = new List<List<Ent>>(); var rowNames = new List<string>();
        for (int k = 0; k < count; k++) {
            double lo = c0 + k * roll, hi = lo + roll;
            var poly = Clean(ClipHalf(ClipHalf(rect, nx, ny, lo, true), nx, ny, hi, false));
            if (poly.Count < 3 || Math.Abs(Area(poly)) < 1e-6) continue;
            string l2 = "Splice " + (k + 1);
            var inPanel = new List<Ent> { Poly(cutL, poly) };
            inPanel.AddRange(RotEnts(MakeLabel(RotL(poly, -phi), l1, l2, textH, penL, l2 + " (panel)"), phi));
            panelEnts.AddRange(inPanel);
            var bpp = Box(poly);
            var asInPanel = MoveEnts(inPanel, -bpp[0], -bpp[1]);   // same orientation as on the panel, moved to origin

            var flat = RotL(poly, -phi);
            double yb = Math.Min(lo * nf.Y, hi * nf.Y);
            var norm = Move(flat, -Box(flat)[0], -yb);
            norm = norm.Select(p => new Pt(p.X, Math.Max(0, Math.Min(roll, p.Y)))).ToList();
            flats.Add(norm); names.Add(l2);

            var single = Move(norm, 0, -Box(norm)[1]);
            var bs = Box(single);
            var se = new List<Ent> { Poly(cutL, single) };
            se.AddRange(MakeLabel(single, l1, l2, textH, penL, l2));
            rowsInPanel.Add(asInPanel); rowsHoriz.Add(se); rowNames.Add(l2);   // individual splices go only into _All.dxf
            Log.AppendLine("  " + l2 + ": " + single.Count + " sides, " + (bs[2] - bs[0]).ToString("0.000", IC) + " in long along fibres x " +
                           (bs[3] - bs[1]).ToString("0.000", IC) + " in across fibres, area " + (Area(single) / 144).ToString("0.00", IC) + " ft^2");
        }
        panelEnts.Add(Text("REF", L / 2, W + 1.5, 1.5, 0, l1 + "  -  " + flats.Count + " splices  -  panel " + F(W) + " x " + F(L) + " in, roll " + F(roll) + " in"));

        // compare: corners separated (free) vs corner splices paired; keep the shorter (tie -> paired)
        List<int> order; double len;
        RequirePair = false;
        var nest = Nest(flats, roll, gap, out order, out len);
        if (flats.Count >= 3 && flats.Count <= 6) {
            List<int> ordP; double lenP;
            RequirePair = true;
            var nestP = Nest(flats, roll, gap, out ordP, out lenP);
            RequirePair = false;
            Log.AppendLine("Roll length, best with corner splices apart/any order: " + len.ToString("0.00", IC) +
                           " in;  with corner splices paired: " + (nestP == null ? "n/a" : lenP.ToString("0.00", IC) + " in"));
            if (nestP != null && lenP <= len + 0.01) { nest = nestP; order = ordP; len = lenP; Log.AppendLine("  -> using paired layout"); }
            else Log.AppendLine("  -> using separated layout");
        }
        // rectangular splices narrower than the roll (e.g. 0/90 deg end splices): drop them to the bottom edge
        // of the roll so they all sit level - only when nothing else shares their stretch of roll
        for (int i = 0; i < nest.Count; i++) {
            var pc = nest[i]; var bi = Box(pc);
            bool isRect = pc.Count == 4 && Enumerable.Range(0, 4).All(j => {
                var a = pc[j]; var b = pc[(j + 1) % 4];
                return Math.Abs(a.X - b.X) < 1e-6 || Math.Abs(a.Y - b.Y) < 1e-6; });
            if (!isRect || bi[1] < 1e-6) continue;
            bool shared = false;
            for (int j = 0; j < nest.Count; j++) {
                if (j == i) continue; var bj = Box(nest[j]);
                if (bj[0] < bi[2] - 1e-6 && bj[2] > bi[0] + 1e-6) { shared = true; break; }
            }
            if (!shared) nest[i] = Move(pc, 0, -bi[1]);
        }
        var nestEnts = new List<Ent>();
        for (int i = 0; i < nest.Count; i++) {
            nestEnts.Add(Poly(cutL, nest[i]));
            nestEnts.AddRange(MakeLabel(nest[i], l1, names[order[i]], textH, penL, names[order[i]] + " (nest)"));
        }
        nestEnts.Add(Text("REF", len / 2, roll + 1.5, 1.5, 0, l1 + "  -  roll length " + len.ToString("0.00", IC) + " in (" + (len / 12).ToString("0.00", IC) + " ft)"));
        Log.AppendLine("Nest order along roll: " + string.Join(", ", order.Select(i => names[i]).ToArray()) +
                       "; roll length used = " + len.ToString("0.00", IC) + " in (" + (len / 12).ToString("0.00", IC) + " ft), part gap " + F(gap) + " in");

        // ---- everything in one drawing: panel, roll nest, then one row per splice (in-panel | horizontal) ----
        double sp = 10, th2 = 1.5;
        var all = new List<Ent>();
        double cursor = 0;                                            // top of next section (builds downward)
        Func<List<Ent>, double[]> boxOf = ents => Box(ents.SelectMany(e => e.Pts).ToList());
        Action<List<Ent>, double, string> place = (ents, x0, heading) => {
            var bb = boxOf(ents);
            all.Add(Text("REF", x0 + (bb[2] - bb[0]) / 2, cursor - th2, th2, 0, heading));
            all.AddRange(MoveEnts(ents, x0 - bb[0], cursor - th2 - 2 - bb[3]));
        };

        var panelNoTitle = panelEnts.Where(e => !(e.Kind == "TEXT" && e.Layer == "REF")).ToList();
        var nestNoTitle = nestEnts.Where(e => !(e.Kind == "TEXT" && e.Layer == "REF")).ToList();
        place(panelNoTitle, 0, "PANEL - " + l1 + " - " + F(W) + " x " + F(L) + " in, " + flats.Count + " splices");
        // one-piece copy of the panel beside it: outer outline once + each splice seam once (no doubled lines)
        // + the splice labels, all in one DXF block so it selects and moves as a single object
        var blk = new List<Ent> { Poly(cutL, rect) };
        for (int k = 1; k < count; k++) {
            double cs = c0 + k * roll; var hits = new List<Pt>();
            for (int j = 0; j < 4; j++) {
                Pt a = rect[j], b = rect[(j + 1) % 4];
                double da = nx * a.X + ny * a.Y - cs, db = nx * b.X + ny * b.Y - cs;
                if (Math.Abs(da - db) < 1e-12) continue;
                double t = da / (da - db);
                if (t < -1e-9 || t > 1 + 1e-9) continue;
                var p = new Pt(a.X + t * (b.X - a.X), a.Y + t * (b.Y - a.Y));
                if (hits.All(q => Dist(q, p) > 1e-6)) hits.Add(p);
            }
            if (hits.Count == 2 && Dist(hits[0], hits[1]) > 1e-6) blk.Add(Line(cutL, hits[0].X, hits[0].Y, hits[1].X, hits[1].Y));
        }
        blk.AddRange(panelEnts.Where(e => e.Layer == penL));
        var ins = new Ent(); ins.Kind = "INSERT"; ins.Layer = cutL; ins.Text = "PANEL_PLY" + ply + "_ONE_PIECE"; ins.Block = blk;
        ins.Pts = new List<Pt> { new Pt(0, 0), new Pt(0, 0), new Pt(L, W) };
        place(new List<Ent> { ins }, L + 15, "PANEL, ONE PIECE - " + l1 + " - " + F(W) + " x " + F(L) + " in");
        { var bb = boxOf(panelNoTitle); cursor -= th2 + 2 + (bb[3] - bb[1]) + sp; }
        place(nestNoTitle, 0, "ROLL NEST - " + F(roll) + " in roll - length " + len.ToString("0.00", IC) + " in");
        { var bb = boxOf(nestNoTitle); cursor -= th2 + 2 + (bb[3] - bb[1]) + sp; }
        // (no individual splice drawings - panel and roll nest only)
        LastAll = all; LastTitle = l1; LastLen = len; LastCount = flats.Count;
        LastPanelSvg = Svg(panelEnts, cutL); LastNestSvg = Svg(nestEnts, cutL);
        LastBody = "<h2>Panel</h2>" + LastPanelSvg + "<h2>Roll nest</h2>" + LastNestSvg;
        if (!write) return Log.ToString();
        WriteDxf(fbase + "_All.dxf", all, cutL, penL);

        html.Append("<!DOCTYPE html><html><head><meta charset='utf-8'><title>" + Html(l1) + "</title></head><body style='font-family:Arial;margin:16px'>");
        html.Append("<h2>Panel</h2>" + Svg(panelEnts, cutL) + "<h2>Roll nest</h2>" + Svg(nestEnts, cutL));
        html.Append("<pre>" + Log.ToString() + "</pre></body></html>");
        File.WriteAllText(fbase + "_Preview.html", html.ToString(), new UTF8Encoding(false));
        return Log.ToString();
    }

    static List<Ent> LastAll; static string LastTitle, LastBody, LastPanelSvg, LastNestSvg; static double LastLen; static int LastCount;

    // ---------- several plies of one panel -> one combined DXF + one combined HTML preview ----------
    public static string RunMany(double L, double W, double roll, string[] plies, double[] angs, string outDir,
                                 double textH, double gap, string cutL, string penL) {
        Directory.CreateDirectory(outDir);
        var all = new List<Ent>(); var body = new StringBuilder(); var log = new StringBuilder(); var toc = new StringBuilder();
        double cursor = 0, hh = 3, sp = 30, totalLen = 0;
        for (int i = 0; i < plies.Length; i++) {
            string lg = Run(L, W, roll, angs[i], plies[i], outDir, textH, gap, cutL, penL, false);
            log.Append(lg).AppendLine();
            var bb = Box(LastAll.SelectMany(e => e.Pts).ToList());
            all.Add(Text("REF", (bb[2] - bb[0]) / 2, cursor - hh, hh, 0, LastTitle.ToUpperInvariant().Replace("%%D", "%%d")));
            all.AddRange(MoveEnts(LastAll, -bb[0], cursor - hh - 4 - bb[3]));
            cursor -= hh + 4 + (bb[3] - bb[1]) + sp;
            totalLen += LastLen;
            toc.Append("<div class='card'><div class='ply'>" + Html(LastTitle) + "</div>" +
                       "<div class='sub'>" + LastCount + " splices &middot; roll " + LastLen.ToString("0.0", IC) + " in (" + (LastLen / 12).ToString("0.00", IC) + " ft)</div>" +
                       "<div class='lbl'>Panel</div>" + LastPanelSvg + "<div class='lbl'>Roll nest</div>" + LastNestSvg + "</div>");
            body.Append("<details><summary>" + Html(LastTitle) + " - splice sizes</summary><pre>" + Html(lg) + "</pre></details>");
        }
        string fb = Path.Combine(outDir, "Panel" + F(W) + "x" + F(L) + "_Roll" + F(roll));
        WriteDxf(fb + "_AllPlies.dxf", all, cutL, penL);
        string title = "Panel " + F(W) + " x " + F(L) + " in, roll " + F(roll) + " in - " + plies.Length + " plies";
        File.WriteAllText(fb + "_Preview.html",
            "<!DOCTYPE html><html><head><meta charset='utf-8'><title>" + Html(title) + "</title><style>" +
            "body{font-family:Arial,sans-serif;margin:16px;background:#f4f4f4}" +
            ".grid{display:flex;flex-direction:column;align-items:center;gap:14px}" +
            ".grid .card{width:41.25%;min-width:446px;box-sizing:border-box}" +
            ".card{background:#fff;border:1px solid #ccc;border-radius:6px;padding:10px}" +
            ".card svg{border:none !important;max-height:none !important}" +
            ".ply{font-size:18px;font-weight:bold}.sub{color:#555;font-size:13px;margin:2px 0 6px}" +
            ".lbl{color:#777;font-size:12px;margin-top:6px}details{margin-top:8px}pre{font-size:12px}" +
            "</style></head><body>" +
            "<h1 style='margin:0 0 4px;text-align:center'>" + Html(title) + "</h1>" +
            "<div style='color:#555;margin-bottom:12px;text-align:center'>Total roll length, all plies: " + totalLen.ToString("0.0", IC) + " in (" + (totalLen / 12).ToString("0.00", IC) + " ft)" +
            " &middot; <span style='color:#c00'>red = cut</span> &middot; <span style='color:#00c000'>green = pen</span></div>" +
            "<div class='grid'>" + toc + "</div><div style='width:41.25%;min-width:446px;margin:0 auto'><h2 style='margin-top:24px'>Details</h2>" + body + "</div></body></html>", new UTF8Encoding(false));
        log.AppendLine("Combined files: " + Path.GetFileName(fb + "_AllPlies.dxf") + ", " + Path.GetFileName(fb + "_Preview.html"));
        return log.ToString();
    }
}
'@

if (-not ('PlySplicer' -as [type])) { Add-Type -TypeDefinition $src -Language CSharp -ReferencedAssemblies System.Core }

if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'out' }
$OutDir = [System.IO.Path]::GetFullPath($OutDir)
if ($Plies) {
    # e.g. -Plies "1:0,2:60,3:-60"  -> one combined DXF + one combined preview
    $ids = @(); $angs = @()
    foreach ($item in ($Plies -split ',')) {
        $kv = $item.Trim() -split ':'
        if ($kv.Count -ne 2) { throw "Bad -Plies entry '$item' (use ply:angle, e.g. 2:60)" }
        $ids += $kv[0].Trim(); $angs += [double]::Parse($kv[1].Trim(), [Globalization.CultureInfo]::InvariantCulture)
    }
    [PlySplicer]::RunMany($PanelLength, $PanelWidth, $RollWidth, [string[]]$ids, [double[]]$angs, $OutDir, $TextHeight, $NestGap, $CutLayer, $PenLayer)
} else {
    if ($Ply -eq '' -or $null -eq $Angle) { throw 'Give -Angle and -Ply, or -Plies "1:0,2:60,..."' }
    [PlySplicer]::Run($PanelLength, $PanelWidth, $RollWidth, $Angle, $Ply, $OutDir, $TextHeight, $NestGap, $CutLayer, $PenLayer, $true)
}
Write-Output "Files written to $OutDir"

