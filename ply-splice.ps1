<#
.SYNOPSIS
  Generates ply splice cut files (DXF, R12, inches) for a rectangular composite panel skin.

.DESCRIPTION
  The panel is drawn with -PanelLength horizontal (X, the panel "width" in the window) and
  -PanelWidth vertical (Y, the panel "height" in the window), exactly as given (never swapped).
  The ply angle is measured from 0 deg = vertical, positive = counterclockwise.
  Prepreg strips of the full roll width are patterned across the panel, numbered from the
  left / bottom-left corner; each strip clipped to the panel is one splice (no trim allowance).
    -Material Tape   : butt splices (strips butted edge-to-edge)
    -Material Fabric : overlap splices (strips lap by -Overlap, 0.5 to 1.0 in)
  With -Plies the plies are one laminate in stacking order. Plies whose splices run the same
  way (within 15 deg) are staggered automatically by shifting the whole strip pattern across
  the fibres: fewest splices, then the best balance of the widest narrowest piece and splices
  as close to midway between the nearby same-direction plies' splices as possible
  (unstaggered plies stay centred and symmetric). -Stagger Even instead spreads same-angle plies
  over the strip pitch in equal steps (evenly spaced when overlaid), the whole set slid together
  to where the pieces come out biggest. Rules:
    adjacent same-direction plies: splices >= 3 in apart (tape) / >= 6 in apart (fabric)
    fewer than 6 plies between:   splices not within 1.5 in of each other
    fabric, within one ply:       splices >= 24 in apart (needs roll >= 24 in + overlap)
  A pass/fail check of these rules goes into the log and the preview.

  Outputs (in -OutDir):
    With -Plies (several plies stacked; -Outputs picks which parts go in the DXF):
      Panel<W>x<L>_<N>Ply.dxf               one drawing, each part under a heading:
          PANEL LAYOUT (always; all plies overlaid, spliced panel + one-piece + level-text copies),
          ROLL NEST (Roll), PRINT PAGES (Roll; each ply's panel + roll nest in an 8.5 x 11 frame, a second page with level text; layer 0), CRAFT PAPER TEMPLATES one sheet per ply and ALL PLIES and ALL ANGLES (one set per
          angle and stagger) on 48 in tall sheets up to 215 in long, each cut to the length it needs (Template), INDIVIDUAL SPLICES (Splices).
          (-Name "x" puts "x_" in front of the file names.)
      Panel<W>x<L>_<N>Ply_Preview.html                  panel previews + rule check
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
    [double]$TextHeight = 2.0,                            # max label text height (in)
    [double]$NestGap = 1.0,                               # min clearance between templates on the roll (in)
    [string]$CutLayer = 'CUT',
    [string]$PenLayer = 'PEN',
    [ValidateSet('Tape', 'Fabric')][string]$Material = 'Tape',   # Tape = butt splices edge-to-edge; Fabric = overlap splices
    [double]$Overlap = 0.5,                               # Fabric overlap (in), 0.5 to 1.0
    [string]$Outputs = 'Panel,Roll,Template,Splices',     # DXF files to write with -Plies (any of these four)
    [string]$Name = '',                                   # optional panel name, put in front of the file names
    [ValidateSet('Best', 'Even')][string]$Stagger = 'Best',   # how plies are staggered:
                                                          #   Best      - shift the strip pattern for the biggest pieces / midway splices
                                                          #   Even      - same-angle plies shifted in equal steps (evenly spaced when overlaid)
    [switch]$FreeFirst,                                   # the first ply of each direction may move too (default: it starts centred)
    [double]$MinStagger = 0,                              # min stagger, adjacent same-direction plies (in); 0 = 3 Tape / 6 Fabric
    [double]$MinSpacing = 1.5,                            # min splice spacing, same-direction plies with fewer than 6 between (in)
    [string]$Label = 'Ply,Angle,Splice,Arrow',          # on each splice in the DXFs: any of Name (panel name), Ply, Angle, Splice, Arrow
    [switch]$ShowProgress,                                # print "PROGRESS step total message" lines while working (for the window)
    [switch]$CheckOnly                                    # quick layout check: stagger + rule check + splice lines, no files
)

$ErrorActionPreference = 'Stop'
if ($PanelLength -le 0 -or $PanelWidth -le 0 -or $RollWidth -le 0) { throw 'Dimensions must be positive.' }
if ($Material -eq 'Fabric' -and ($Overlap -lt 0.5 -or $Overlap -gt 1.0)) { throw 'Overlap must be 0.5 to 1.0 in.' }
if ($Material -eq 'Fabric' -and $Overlap -ge $RollWidth / 2) { throw 'Overlap is too large for this roll width.' }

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
    static string Visible(string s) { return s.Replace("%%d", "\u00B0").Replace("%%p", "\u00B1"); }
    static string Html(string s) { return s.Replace("&", "&amp;").Replace("<", "&lt;").Replace("%%d", "&#176;").Replace("%%p", "&#177;"); }   // ASCII-safe degree / plus-minus signs

    // ---- label text: which parts go on each splice (set per run) ----
    public static bool LabelName = false, LabelPly = true, LabelAngle = true, LabelSplice = true, LabelArrow = true;
    public static string PanelLabelName = "";
    // the text lines for a splice. l1 = "Ply <id> (<angle>%%d)", l2 = "Splice <k>"
    static List<string> LabelLines(string l1, string l2) {
        var res = new List<string>();
        if (LabelName && PanelLabelName.Length > 0) res.Add(PanelLabelName);
        var ma = System.Text.RegularExpressions.Regex.Match(l1 ?? "", @"^Angle (.*)$");   // angle only (no ply number)
        if (ma.Success) {
            if (LabelAngle) res.Add(ma.Groups[1].Value);
            if (LabelSplice && !string.IsNullOrEmpty(l2)) res.Add(l2);
            return res;
        }
        var m = System.Text.RegularExpressions.Regex.Match(l1 ?? "", @"^Ply (\S+) \((.*)\)$");
        string plyId = m.Success ? m.Groups[1].Value : "", angT = m.Success ? m.Groups[2].Value : "";
        if (!m.Success) { if (LabelPly || LabelAngle) res.Add(l1); }
        else if (LabelPly && LabelAngle) res.Add(l1);
        else if (LabelPly) res.Add("Ply " + plyId);
        else if (LabelAngle) res.Add(angT);
        if (LabelSplice && !string.IsNullOrEmpty(l2)) res.Add(l2);
        return res;
    }
    const double CharW = 0.6;   // text width per character, x text height (for the arrow length)

    // Label block: the chosen text lines + a double-ended fibre arrow as long as the text, text horizontal in the
    // polygon's frame. arrowDeg turns only the arrow (used where the text is level but the fibres are not).
    static List<Ent> MakeLabel(List<Pt> poly, string l1, string l2, double hMax, string layer, string who) {
        return MakeLabel(poly, l1, l2, hMax, layer, who, 0);
    }
    static List<Ent> MakeLabel(List<Pt> poly, string l1, string l2, double hMax, string layer, string who, double arrowDeg) {
        var txt = LabelLines(l1, l2); int nl = txt.Count;
        double[] b = Box(poly); double bw0 = b[2] - b[0], bh0 = b[3] - b[1];
        double A = Area(poly), cx = 0, cy = 0;
        for (int i = 0; i < poly.Count; i++) {
            Pt u = poly[i], v = poly[(i + 1) % poly.Count]; double cr = u.X * v.Y - v.X * u.Y;
            cx += (u.X + v.X) * cr; cy += (u.Y + v.Y) * cr;
        }
        cx /= 6 * A; cy /= 6 * A;
        int nch = Math.Max(1, txt.Count == 0 ? 6 : txt.Max(s => Visible(s).Length));
        double step = Math.Max(Math.Min(bw0, bh0) / 30.0, 0.02);
        var cands = new List<Pt>();
        cands.Add(new Pt(cx, cy));
        for (double x = b[0]; x <= b[2]; x += step)
            for (double y = b[1]; y <= b[3]; y += step)
                if (Inside(poly, x, y)) cands.Add(new Pt(x, y));
        double fx = cx, fy = cy;
        cands = cands.OrderBy(q => (q.X - fx) * (q.X - fx) + (q.Y - fy) * (q.Y - fy)).ToList();

        // height of the label block in text heights: the text lines + the arrow (a tilted arrow needs more room)
        double arrH = Math.Abs(Math.Sin(arrowDeg * Math.PI / 180)) * nch * CharW / 2 + 0.3;   // arrow half-height
        double boxLines = !LabelArrow ? 1.6 * nl + 0.2 : Math.Abs(arrowDeg % 180) < 1e-9 ? 1.6 * nl + 0.6 : 1.6 * nl + 2 * arrH + 0.3;
        if (nl == 0 && !LabelArrow) return new List<Ent>();   // nothing to draw
        double hUse = -1; Pt at = new Pt(cx, cy);
        for (double h = hMax; h >= 0.1 && hUse < 0; h *= 0.92) {
            double hw = nch * 0.8 * h / 2 + 0.25 * h, hh = boxLines * h / 2 + 0.25 * h;
            if (2 * hw > bw0 || 2 * hh > bh0) continue;
            foreach (var c in cands) {
                if (Inside(poly, c.X - hw, c.Y - hh) && Inside(poly, c.X + hw, c.Y - hh) &&
                    Inside(poly, c.X + hw, c.Y + hh) && Inside(poly, c.X - hw, c.Y + hh)) { hUse = h; at = c; break; }
            }
        }
        if (hUse < 0) { hUse = 0.1; Log.AppendLine("  WARNING: label for " + who + " does not fully fit; placed at centroid at 0.1 in."); }

        double H = hUse, bh = boxLines * H;
        double top = at.Y + bh / 2, bot = at.Y - bh / 2;
        var r = new List<Ent>();
        for (int k = 0; k < nl; k++) r.Add(Text(layer, at.X, top - H - 1.6 * H * k, H, 0, txt[k]));
        // double-ended arrow along the fibres, exactly as long as the longest text line
        double tw = nch * CharW * H, ay = Math.Abs(arrowDeg % 180) < 1e-9 ? bot + 0.35 * H : bot + arrH * H;
        var arrow = new List<Ent> {
            Line(layer, -tw / 2, 0, tw / 2, 0),
            Line(layer, tw / 2, 0, tw / 2 - 0.6 * H, 0.3 * H), Line(layer, tw / 2, 0, tw / 2 - 0.6 * H, -0.3 * H),
            Line(layer, -tw / 2, 0, -tw / 2 + 0.6 * H, 0.3 * H), Line(layer, -tw / 2, 0, -tw / 2 + 0.6 * H, -0.3 * H) };
        if (LabelArrow) r.AddRange(MoveEnts(RotEnts(arrow, arrowDeg), at.X, nl == 0 ? at.Y : ay));
        return r;
    }

    // the label of a piece that was turned (on the roll or the paper): made on the piece as it was (src), then
    // turned and moved exactly like the piece, so the text keeps its place and direction on the piece
    static List<Ent> TurnedLabel(List<Pt> src, List<Pt> placed, string l1, string l2, double hMax, string layer, string who) {
        double ang; Pt t;
        if (!FindTurn(src, placed, out ang, out t)) return MakeLabel(placed, l1, l2, hMax, layer, who);
        return MoveEnts(RotEnts(MakeLabel(src, l1, l2, hMax, layer, who), ang), t.X, t.Y);
    }
    // placed = src turned by ang (deg, CCW) and moved by t; false if the shapes don't match that way
    static bool FindTurn(List<Pt> src, List<Pt> placed, out double ang, out Pt t) {
        ang = 0; t = new Pt(0, 0);
        int n = src.Count; if (n != placed.Count || n < 3) return false;
        var a = new List<Pt>(src); var p = new List<Pt>(placed);
        if (Area(a) < 0) a.Reverse();
        if (Area(p) < 0) p.Reverse();
        bool found = false; double bestW = double.PositiveInfinity;
        for (int s = 0; s < n; s++) {
            double th = Math.Atan2(p[(s + 1) % n].Y - p[s].Y, p[(s + 1) % n].X - p[s].X) - Math.Atan2(a[1].Y - a[0].Y, a[1].X - a[0].X);
            double c = Math.Cos(th), sn = Math.Sin(th);
            double tx = p[s].X - (a[0].X * c - a[0].Y * sn), ty = p[s].Y - (a[0].X * sn + a[0].Y * c);
            bool ok = true;
            for (int i = 0; i < n && ok; i++) {
                Pt q = a[i], w = p[(s + i) % n];
                if (Math.Abs(q.X * c - q.Y * sn + tx - w.X) > 1e-3 || Math.Abs(q.X * sn + q.Y * c + ty - w.Y) > 1e-3) ok = false;
            }
            // a symmetric piece (e.g. a rectangle) matches more than one way round: keep the one closest to upright
            if (ok) {
                double d = th * 180 / Math.PI; double dw = Math.Abs(((d % 360) + 540) % 360 - 180);
                if (!found || dw < bestW - 1e-6) { found = true; bestW = dw; ang = d; t = new Pt(tx, ty); }
            }
        }
        return found;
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
    static List<List<Pt>> Options(List<Pt> p, double roll, double stackGap) {
        var res = new List<List<Pt>>(); var seen = new List<string>();
        // on the roll every piece stays right side up (as on the panel, fibres along the roll); only the paper
        // template sheet (stackGap > 0) may also turn a piece 180 deg
        for (int rot = 0; rot <= (stackGap > 0 ? 180 : 0); rot += 180) {
            var q = rot == 0 ? p : p.Select(v => new Pt(-v.X, roll - v.Y)).ToList();
            q = Move(q, -Box(q)[0], 0);
            var bq = Box(q);
            var dys = new List<double> { 0, -bq[1], roll - bq[3] };
            if (stackGap > 0) {   // paper sheet: also rows stacked up from the bottom edge
                double ph = bq[3] - bq[1];
                for (double y = ph + stackGap; y + ph <= roll + 1e-9; y += ph + stackGap) dys.Add(y - bq[1]);
            }
            foreach (var dy in dys) {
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
        return Nest(pieces, roll, gap, out order, out length, 6, false);
    }
    static List<List<Pt>> Nest(List<List<Pt>> pieces, double roll, double gap, out List<int> order, out double length, int exhaustiveMax, bool stack) {
        int n = pieces.Count;
        var opts = pieces.Select(p => Options(p, roll, stack ? gap : 0)).ToList();
        var orders = new List<List<int>>();
        if (n <= 7) Perms(new List<int>(), Enumerable.Range(0, n).ToList(), orders);
        List<List<Pt>> best = null; order = null; length = double.PositiveInfinity;

        if (n <= exhaustiveMax) {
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

    // standard form: counter-clockwise, starting at the lowest-left corner
    static List<List<Pt>> StdForm(List<List<Pt>> pieces) {
        return pieces.Select(p0 => {
            var p = new List<Pt>(p0); if (Area(p) < 0) p.Reverse();
            int s0 = Enumerable.Range(0, p.Count).OrderBy(i => Math.Round(p[i].Y, 6)).ThenBy(i => p[i].X).First();
            return p.Skip(s0).Concat(p.Take(s0)).ToList();
        }).ToList();
    }
    // turns to try for each piece (0/90/180/270 deg and every angle that lays an edge along or across the
    // sheet), each moved to the origin; only those that fit the height H (or the lowest one if none fits)
    static List<List<KeyValuePair<double, List<Pt>>>> RotOpts(List<List<Pt>> pieces, double H) {
        var rots = new List<List<KeyValuePair<double, List<Pt>>>>();
        foreach (var p in pieces) {
            var angs = new List<double> { 0, 90, 180, 270 };
            for (int i = 0; i < p.Count; i++) {
                Pt a = p[i], b = p[(i + 1) % p.Count];
                double th = Math.Atan2(b.Y - a.Y, b.X - a.X) * 180 / Math.PI;
                for (int k = 0; k < 4; k++) angs.Add(-th + 90 * k);
            }
            var list = new List<KeyValuePair<double, List<Pt>>>(); var seen = new HashSet<string>();
            foreach (var a0 in angs) {
                double a = Math.Round(((a0 % 360) + 360) % 360, 4);
                if (!seen.Add(a.ToString(IC))) continue;
                var r = RotL(p, a); var b = Box(r);
                list.Add(new KeyValuePair<double, List<Pt>>(a, Move(r, -b[0], -b[1])));
            }
            var fit = list.Where(kv => { var b = Box(kv.Value); return b[3] - b[1] <= H + 1e-9; }).ToList();
            if (fit.Count == 0) fit = new List<KeyValuePair<double, List<Pt>>> { list.OrderBy(kv => Box(kv.Value)[3]).First() };
            rots.Add(fit);
        }
        return rots;
    }
    static List<List<int>> HeurOrders(List<List<Pt>> pieces, List<List<KeyValuePair<double, List<Pt>>>> rots, int nRandom) {
        int n = pieces.Count; var idx = Enumerable.Range(0, n).ToList(); var orders = new List<List<int>>();
        orders.Add(idx.OrderByDescending(i => Math.Abs(Area(pieces[i]))).ToList());
        orders.Add(idx.OrderByDescending(i => rots[i].Min(kv => Box(kv.Value)[2])).ToList());
        orders.Add(idx.OrderByDescending(i => rots[i].Max(kv => Box(kv.Value)[2])).ToList());
        orders.Add(new List<int>(idx));
        var rnd = new Random(12345);
        for (int t = 0; t < nRandom; t++) orders.Add(idx.OrderBy(i => rnd.Next()).ToList());
        return orders;
    }

    // ---------- several template sheets of at most Lmax (usable) long ----------
    public class TSheet { public List<List<Pt>> P = new List<List<Pt>>(); public List<int> Idx = new List<int>(); public List<double> Rot = new List<double>(); public double Len; }

    // fill sheets one at a time: go through the pieces in order, place each where it fits on this sheet
    // (the placement rule as in TNest, but never past Lmax); pieces that don't fit wait for the next sheet
    static List<TSheet> GreedySheets(List<List<KeyValuePair<double, List<Pt>>>> rots, List<int> ord, int rule, double H, double Lmax, double gap) {
        var rem = new List<int>(ord); var sheets = new List<TSheet>();
        while (rem.Count > 0) {
            var S = new TSheet(); var left = new List<int>();
            foreach (int k in rem) {
                List<Pt> bp = null; double bs = 0, by = 0, ba = 0, bk = double.PositiveInfinity, bnl = 0;
                foreach (var kv in rots[k]) {
                    var q = kv.Value; double h = Box(q)[3], w = Box(q)[2];
                    var ys = new List<double> { 0, H - h };
                    foreach (var P in S.P) { var b = Box(P); ys.Add(b[3] + gap); ys.Add(b[1] - gap - h); }
                    foreach (var y0 in ys) {
                        double y = Math.Round(y0, 9);
                        if (y < -1e-9 || y + h > H + 1e-9) { if (!(h > H && y == 0)) continue; }
                        var o = Move(q, 0, y);
                        double s = PlaceShift(S.P, o, gap);
                        if (s + w > Lmax + 1e-9) continue;
                        double nl = Math.Max(S.Len, s + w);
                        double key = rule == 0 ? nl : (rule == 1 ? s : s + w);
                        if (key < bk - 1e-9 || (Math.Abs(key - bk) <= 1e-9 && (nl < bnl - 1e-9 || (Math.Abs(nl - bnl) <= 1e-9 &&
                            (s < bs - 1e-9 || (Math.Abs(s - bs) <= 1e-9 && y < by - 1e-9)))))) {
                            bk = key; bnl = nl; bs = s; by = y; ba = kv.Key; bp = Move(o, s, 0);
                        }
                    }
                }
                if (bp != null) { S.P.Add(bp); S.Idx.Add(k); S.Rot.Add(ba); S.Len = bnl; } else left.Add(k);
            }
            if (S.P.Count == 0) {   // a piece longer than the sheet: it goes on a sheet of its own (and runs past it)
                int k = rem[0]; var kv = rots[k].OrderBy(r => Box(r.Value)[2]).First();
                S.P.Add(kv.Value); S.Idx.Add(k); S.Rot.Add(kv.Key); S.Len = Box(kv.Value)[2];
                left = rem.Skip(1).ToList();
            }
            sheets.Add(S); rem = left;
        }
        return sheets;
    }

    // whole groups (a ply, a template set) nested on their own, then packed onto sheets as blocks (biggest
    // first, each onto the first sheet it fits, turned 180 deg if that fits better); null if a block is too long
    static List<TSheet> BlockSheets(List<Tuple<List<List<Pt>>, List<int>, List<double>, double>> blocks, double H, double Lmax, double gap) {
        if (blocks.Any(b => b.Item4 > Lmax + 1e-9)) return null;
        var sheets = new List<TSheet>();
        foreach (var B in blocks.OrderByDescending(b => b.Item4)) {
            bool done = false;
            foreach (var S in sheets.Concat(new[] { new TSheet() }).ToList()) {
                double bestNl = double.PositiveInfinity, bestS = 0; List<List<Pt>> bestP = null; bool bestFlip = false;
                foreach (bool flip in new[] { false, true }) {
                    var P = flip ? B.Item1.Select(pc => pc.Select(p => new Pt(B.Item4 - p.X, H - p.Y)).ToList()).ToList() : B.Item1;
                    double s = 0;
                    foreach (var pc in P) s = Math.Max(s, PlaceShift(S.P, pc, gap));
                    for (int it = 0; it < 20; it++) {
                        double extra = 0;
                        foreach (var pc in P) extra = Math.Max(extra, PlaceShift(S.P, Move(pc, s, 0), gap));
                        if (extra < 1e-7) break; s += extra;
                    }
                    double nl = Math.Max(S.Len, s + B.Item4);
                    if (nl <= Lmax + 1e-9 && nl < bestNl - 1e-9) { bestNl = nl; bestS = s; bestP = P; bestFlip = flip; }
                }
                if (bestP == null) continue;
                foreach (var pc in bestP) S.P.Add(Move(pc, bestS, 0));
                S.Idx.AddRange(B.Item2); S.Rot.AddRange(B.Item3.Select(a => bestFlip ? (a + 180) % 360 : a)); S.Len = bestNl;
                if (!sheets.Contains(S)) sheets.Add(S);
                done = true; break;
            }
            if (!done) return null;
        }
        return sheets;
    }

    // craft paper templates on as many sheets (TemplateMaxL x TemplateH) as needed: the fewest sheets wins
    // (then the least paper); whole plies / sets kept together when that needs no more sheets
    static List<Ent> MultiTemplate(List<List<Pt>> flats, List<string> l1s, List<string> l2s, List<int> groups, string title,
                                   double textH, string cutL, string penL, out string info) {
        double H = TemplateH - 2 * TemplateMargin, Lmax = TemplateMaxL - 2 * TemplateMargin;
        flats = StdForm(flats.Select(f => { var b = Box(f); return Move(f, -b[0], -b[1]); }).ToList());
        var rots = RotOpts(flats, H);
        List<TSheet> best = null;
        Func<List<TSheet>, double> score = sh => sh.Count * 1e6 + sh.Sum(s => s.Len);
        // every order x placement rule at the same time on the PC's cores; then the best, in a fixed order
        var ords = HeurOrders(flats, rots, 4);
        var res = new List<TSheet>[ords.Count * 3];
        System.Threading.Tasks.Parallel.For(0, res.Length, z => { res[z] = GreedySheets(rots, ords[z / 3], z % 3, H, Lmax, TemplateGap); });
        foreach (var sh in res) if (best == null || score(sh) < score(best) - 1e-6) best = sh;
        // groups as blocks
        var gids = groups.Distinct().ToList();
        var blocks = new List<Tuple<List<List<Pt>>, List<int>, List<double>, double>>();
        foreach (var g in gids) {
            var idx = Enumerable.Range(0, flats.Count).Where(i => groups[i] == g).ToList();
            List<int> o; List<double> r; double l;
            var nb = NestBest(idx.Select(i => flats[i]).ToList(), H, false, out o, out r, out l);
            blocks.Add(Tuple.Create(nb, o.Select(k => idx[k]).ToList(), r, l));
        }
        var bs = BlockSheets(blocks, H, Lmax, TemplateGap);
        bool kept = bs != null && bs.Count <= best.Count;
        if (kept) best = bs;

        // each sheet is only as long as its pieces need (plus the margin at both ends), never more than TemplateMaxL
        var ents = new List<Ent>(); double cur = 0; var parts = new List<string>(); double totL = 0;
        for (int s = 0; s < best.Count; s++) {
            var S = best[s]; double shL; string inf;
            double x0 = S.P.Min(pc => Box(pc)[0]), x1 = S.P.Max(pc => Box(pc)[2]);
            var P = S.P.Select(pc => Move(pc, -x0, 0)).ToList();
            var sheet = Finish(P, S.Idx, S.Rot, x1 - x0, H, l1s, l2s, flats, textH, cutL, penL, 0, out shL, out inf);
            totL += shL;
            ents.Add(Text("REF", shL / 2, cur + 2, 2, 0, title + " - SHEET " + (s + 1) + " OF " + best.Count + " - " + F(TemplateH) + " x " + shL.ToString("0.##", IC) + " in"));
            ents.AddRange(MoveEnts(sheet, 0, cur - TemplateH));
            cur -= TemplateH + 12;
            parts.Add("sheet " + (s + 1) + ": " + S.P.Count + " pieces, " + F(TemplateH) + " x " + shL.ToString("0.##", IC) + " in");
        }
        bool tooBig = best.Any(S => S.P.Any(pc => { var b = Box(pc); return b[2] > Lmax + 1e-6 || b[3] > H + 1e-6; }));
        info = best.Count + " sheet" + (best.Count == 1 ? "" : "s") + ", " + F(TemplateH) + " in tall, at most " + F(TemplateMaxL) + " in long, " +
               totL.ToString("0.##", IC) + " in of paper in all (" + string.Join("; ", parts.ToArray()) + ")" +
               (kept ? ", each ply kept together" : "") +
               (tooBig ? "  WARNING: a splice is bigger than the sheet allows and runs past it" : "");
        return ents;
    }

    // ---------- craft paper template nesting: any rotation, sheet of fixed height H, shortest sheet ----------
    // Each piece may turn to any angle (no mirroring). Tried: 0/90/180/270 deg and every angle that lays one
    // of its edges along or across the sheet. Pieces are placed one by one, each sliding left from a set of
    // heights (sheet bottom/top, against the top or bottom of pieces already placed); many piece orders are
    // tried and the shortest sheet kept.
    static List<List<Pt>> TNest(List<List<Pt>> pieces, double H, double gap, bool quick, out List<int> order, out List<double> rotOut, out double length) {
        int n = pieces.Count;
        pieces = StdForm(pieces);
        var rots = RotOpts(pieces, H);
        var orders = new List<List<int>>();
        if (n <= 4) Perms(new List<int>(), Enumerable.Range(0, n).ToList(), orders);
        else orders = HeurOrders(pieces, rots, quick ? 4 : 16);
        List<List<Pt>> best = null; order = null; rotOut = null; length = double.PositiveInfinity;
        // placement rules tried for every order: 0 = keep the sheet shortest so far, 1 = furthest left then lowest,
        // 2 = piece's own right edge furthest left
        for (int rule = 0; rule < 3; rule++)
        foreach (var ord in orders) {
            var placed = new List<List<Pt>>(); var pr = new List<double>(); double len = 0; bool abort = false;
            foreach (int k in ord) {
                List<Pt> bp = null; double bs = 0, by = 0, ba = 0, bk = double.PositiveInfinity, bnl = 0;
                foreach (var kv in rots[k]) {
                    var q = kv.Value; double h = Box(q)[3];
                    var ys = new List<double> { 0, H - h };
                    foreach (var P in placed) { var b = Box(P); ys.Add(b[3] + gap); ys.Add(b[1] - gap - h); }
                    foreach (var y0 in ys) {
                        double y = Math.Round(y0, 9);
                        if (y < -1e-9 || y + h > H + 1e-9) { if (!(h > H && y == 0)) continue; }
                        var o = Move(q, 0, y);
                        double s = PlaceShift(placed, o, gap), nl = Math.Max(len, s + Box(o)[2]);
                        double key = rule == 0 ? nl : (rule == 1 ? s : s + Box(o)[2]);
                        if (key < bk - 1e-9 || (Math.Abs(key - bk) <= 1e-9 && (nl < bnl - 1e-9 || (Math.Abs(nl - bnl) <= 1e-9 &&
                            (s < bs - 1e-9 || (Math.Abs(s - bs) <= 1e-9 && y < by - 1e-9)))))) {
                            bk = key; bnl = nl; bs = s; by = y; ba = kv.Key; bp = Move(o, s, 0);
                        }
                    }
                }
                placed.Add(bp); pr.Add(ba); len = bnl;
                if (len >= length - 1e-9) { abort = true; break; }
            }
            if (!abort && len < length - 1e-9) { length = len; best = placed; order = new List<int>(ord); rotOut = pr; }
        }
        return best;
    }

    // one craft paper template sheet: TemplateH tall, pieces TemplateGap apart and TemplateMargin in from the
    // edges, each turned to any angle (never mirrored) for the shortest sheet. Pieces come in fibres horizontal;
    // labels: l1s[i] / l2s[i] + fibre arrow. quick = fewer piece orders (for big sheets).
    static List<Ent> TemplateSheet(List<List<Pt>> flats, List<string> l1s, List<string> l2s, double textH, string cutL, string penL,
                                   bool quick, out double sheetL, out string info) {
        return TemplateSheet(flats, l1s, l2s, textH, cutL, penL, null, out sheetL, out info);
    }
    // groups (optional): pieces that belong together (a ply, a template set). Then also tried: nest each group
    // well on its own and slide the groups together as blocks (each block may be turned 180 deg); shorter wins.
    static List<Ent> TemplateSheet(List<List<Pt>> flats, List<string> l1s, List<string> l2s, double textH, string cutL, string penL,
                                   List<int> groups, out double sheetL, out string info) {
        double usable = TemplateH - 2 * TemplateMargin;
        flats = flats.Select(f => { var b = Box(f); return Move(f, -b[0], -b[1]); }).ToList();
        List<int> tOrd; List<double> tRot; double tLen;
        var tNest = NestBest(flats, usable, groups != null, out tOrd, out tRot, out tLen);
        if (groups != null) {
            var gids = groups.Distinct().ToList();
            var blocks = new List<Tuple<List<List<Pt>>, List<int>, List<double>, double>>();
            foreach (var g in gids) {
                var idx = Enumerable.Range(0, flats.Count).Where(i => groups[i] == g).ToList();
                List<int> o; List<double> r; double l;
                var nb = NestBest(idx.Select(i => flats[i]).ToList(), usable, false, out o, out r, out l);
                blocks.Add(Tuple.Create(nb, o.Select(k => idx[k]).ToList(), r, l));
            }
            var blockOrders = new List<List<int>> { Enumerable.Range(0, blocks.Count).ToList(),
                Enumerable.Range(0, blocks.Count).OrderByDescending(b => blocks[b].Item4).ToList(),
                Enumerable.Range(0, blocks.Count).OrderBy(b => blocks[b].Item4).ToList() };
            foreach (var bo in blockOrders) {
                var placed = new List<List<Pt>>(); var ord = new List<int>(); var rot = new List<double>(); double len = 0;
                foreach (int b in bo) {
                    var B = blocks[b]; double bestS = double.PositiveInfinity, bestLen = 0; List<List<Pt>> bestP = null; bool bestFlip = false;
                    foreach (bool flip in new[] { false, true }) {
                        var P = flip ? B.Item1.Select(pc => pc.Select(p => new Pt(B.Item4 - p.X, usable - p.Y)).ToList()).ToList() : B.Item1;
                        double s = 0;
                        foreach (var pc in P) s = Math.Max(s, PlaceShift(placed, pc, TemplateGap));
                        // re-check every piece at the common shift (a piece pushed further right could come near
                        // another one); push on until all are clear
                        for (int it = 0; it < 20; it++) {
                            double extra = 0;
                            foreach (var pc in P) extra = Math.Max(extra, PlaceShift(placed, Move(pc, s, 0), TemplateGap));
                            if (extra < 1e-7) break; s += extra;
                        }
                        double nl = Math.Max(len, s + B.Item4);
                        if (nl < bestS - 1e-9) { bestS = nl; bestLen = s; bestP = P; bestFlip = flip; }
                    }
                    foreach (var pc in bestP) placed.Add(Move(pc, bestLen, 0));
                    ord.AddRange(B.Item2); rot.AddRange(B.Item3.Select(a => bestFlip ? (a + 180) % 360 : a));
                    len = bestS;
                }
                if (len < tLen - 1e-6) { tNest = placed; tOrd = ord; tRot = rot; tLen = len; }
            }
        }
        return Finish(tNest, tOrd, tRot, tLen, usable, l1s, l2s, flats, textH, cutL, penL, 0, out sheetL, out info);
    }

    // best nest of these pieces: TNest on the pieces and on their mirror images (flipped back), and the
    // all-fibres-along-the-sheet layout; the shortest wins
    // remembered results: the same set of pieces is nested once per run (a ply's sheet is reused for the all-plies sheets)
    static Dictionary<string, Tuple<List<List<Pt>>, List<int>, List<double>, double>> NestMemo = new Dictionary<string, Tuple<List<List<Pt>>, List<int>, List<double>, double>>();
    static List<List<Pt>> NestBest(List<List<Pt>> flats, double usable, bool quick, out List<int> tOrd, out List<double> tRot, out double tLen) {
        string key = F(usable) + (quick ? "q" : "") + "|" + string.Join(";", StdForm(flats.Select(f => { var b = Box(f); return Move(f, -b[0], -b[1]); }).ToList())
                         .Select(p => string.Join(" ", p.Select(q => q.X.ToString("0.###", IC) + "," + q.Y.ToString("0.###", IC)).ToArray())).ToArray());
        Tuple<List<List<Pt>>, List<int>, List<double>, double> hit;
        bool found; lock (NestMemo) { found = NestMemo.TryGetValue(key, out hit); }
        if (found) { tOrd = new List<int>(hit.Item2); tRot = new List<double>(hit.Item3); tLen = hit.Item4; return hit.Item1.Select(p => new List<Pt>(p)).ToList(); }
        var res = NestBestRaw(flats, usable, quick, out tOrd, out tRot, out tLen);
        var item = Tuple.Create(res.Select(p => new List<Pt>(p)).ToList(), new List<int>(tOrd), new List<double>(tRot), tLen);
        lock (NestMemo) { NestMemo[key] = item; }
        return res;
    }
    static List<List<Pt>> NestBestRaw(List<List<Pt>> flats, double usable, bool quick, out List<int> tOrd, out List<double> tRot, out double tLen) {
        // the search on the pieces and on their mirror images, with those results flipped back (the sliding works left
        // to right and bottom up, so a mirrored start can find a shorter sheet; flipping back leaves every piece only
        // turned, never mirrored), plus all fibres along the sheet. The five searches run at the same time on the
        // PC's cores; the shortest wins (ties: the earlier one in this list, so the result doesn't depend on timing).
        var mirrors = new int[][] { new[] { 1, 1 }, new[] { -1, 1 }, new[] { 1, -1 }, new[] { -1, -1 } };
        var rN = new List<List<Pt>>[5]; var rO = new List<int>[5]; var rR = new List<double>[5]; var rL = new double[5];
        for (int z = 0; z < 5; z++) rL[z] = double.PositiveInfinity;
        bool flatOk = flats.Count <= 12 && flats.All(f => { var b = Box(f); return b[3] - b[1] <= usable + 1e-9; });
        System.Threading.Tasks.Parallel.For(0, 5, z => {
            if (z < 4) {
                int mx = mirrors[z][0], my = mirrors[z][1];
                List<int> om; List<double> rm; double lm;
                var nm = TNest(flats.Select(f => f.Select(p => new Pt(mx * p.X, my * p.Y)).ToList()).ToList(), usable, TemplateGap, quick, out om, out rm, out lm);
                if (nm == null) return;
                rN[z] = nm.Select(pc => { var q = pc.Select(p => new Pt(mx < 0 ? lm - p.X : p.X, my < 0 ? usable - p.Y : p.Y)).ToList();
                                          if (Area(q) < 0) q.Reverse(); return q; }).ToList();
                rO[z] = om; rL[z] = lm;
                rR[z] = z == 0 ? rm : rm.Select(a => (((mx * my < 0 ? -a : a + 180) % 360) + 360) % 360).ToList();
            } else if (flatOk) {
                List<int> o2; double l2;
                var n2 = Nest(flats, usable, TemplateGap, out o2, out l2, 4, true);
                if (n2 == null) return;
                rN[z] = n2; rO[z] = o2; rL[z] = l2; rR[z] = n2.Select(x => 0.0).ToList();
            }
        });
        int bz = 0;
        for (int z = 1; z < 5; z++) if (rN[z] != null && rL[z] < rL[bz] - 1e-6) bz = z;
        tOrd = rO[bz]; tRot = rR[bz]; tLen = rL[bz];
        return rN[bz];
    }

    // draw a finished template nest: sheet outline (REF), pieces (CUT) and labels (PEN)
    static List<Ent> Finish(List<List<Pt>> tNest, List<int> tOrd, List<double> tRot, double tLen, double usable, List<string> l1s, List<string> l2s, List<List<Pt>> srcs,
                            double textH, string cutL, string penL, double fixedL, out double sheetL, out string info) {
        bool tooTall = tNest.Any(pc => { var b = Box(pc); return b[3] - b[1] > usable + 1e-6; });
        sheetL = fixedL > 0 ? fixedL : Math.Ceiling((tLen + 2 * TemplateMargin) * 100 - 1e-6) / 100;
        var ents = new List<Ent> { Poly("REF", new List<Pt> { new Pt(0, 0), new Pt(sheetL, 0), new Pt(sheetL, TemplateH), new Pt(0, TemplateH) }) };
        for (int i = 0; i < tNest.Count; i++) {
            var pc = Move(tNest[i], TemplateMargin, TemplateMargin);
            ents.Add(Poly(cutL, pc));
            int k = tOrd[i]; string who = Visible(l1s[k]) + " " + l2s[k] + " (template)";
            // the label is made on the piece as it was (fibres horizontal, as on the panel) and turned with the piece,
            // so text and arrow keep their place and direction on the piece (text upside down if the piece is)
            ents.AddRange(TurnedLabel(srcs[k], pc, l1s[k], l2s[k], textH, penL, who));
        }
        info = "sheet " + F(TemplateH) + " in tall x " + sheetL.ToString("0.00", IC) + " in long, " + tNest.Count + " pieces " +
               F(TemplateGap) + " in apart and at least " + F(TemplateMargin) + " in from the sheet edges, area " +
               (TemplateH * sheetL / 144).ToString("0.00", IC) + " ft^2" +
               (tooTall ? "  WARNING: a splice is taller than the sheet allows and runs past it" : "");
        return ents;
    }

    // the same drawing with every entity (and everything inside blocks) on the default layer 0 (no colour of its own)
    static List<Ent> OnLayer0(List<Ent> ents) {
        return ents.Select(e => {
            var n = new Ent(); n.Kind = e.Kind; n.Layer = "0"; n.H = e.H; n.Rot = e.Rot; n.Text = e.Text; n.Pts = e.Pts;
            n.Block = e.Block == null ? null : OnLayer0(e.Block);
            return n;
        }).ToList();
    }

    // box of a drawing including the width of its text (text is centred on its point)
    static double[] TBox(List<Ent> ents) {
        double x0 = double.MaxValue, y0 = double.MaxValue, x1 = double.MinValue, y1 = double.MinValue;
        Action<double, double> add = (x, y) => { x0 = Math.Min(x0, x); y0 = Math.Min(y0, y); x1 = Math.Max(x1, x); y1 = Math.Max(y1, y); };
        foreach (var e in ents) {
            if (e.Kind == "TEXT" && e.Pts.Count > 0) {
                double hw = Visible(e.Text ?? "").Length * CharW * e.H / 2; var p = e.Pts[0];
                add(p.X - hw, p.Y); add(p.X + hw, p.Y + e.H);
            } else foreach (var p in e.Pts) add(p.X, p.Y);
        }
        return new[] { x0, y0, x1, y1 };
    }

    // one printable page: the ply blocks in a grid (row by row, in ply order) inside a frame of 8.5 x 11 proportions;
    // tries every column count, portrait and landscape, and keeps the one the drawing fills best
    static List<Ent> PrintPageL0(List<List<Ent>> blocks, string title) { return OnLayer0(PrintPage(blocks, title)); }
    static List<Ent> PrintPage(List<List<Ent>> blocks, string title) {
        var res = new List<Ent>();
        if (blocks.Count == 0) return res;
        var bx = blocks.Select(b => TBox(b)).ToList();
        bool hasTitle = !string.IsNullOrEmpty(title);   // no title: the ply blocks only
        double gx = 20, gy = 15, titleH = hasTitle ? 6 : 0, titleGap = hasTitle ? gy : 0;
        double bestFill = -1, bestW = 0, bestH = 0, fW = 0, fH = 0; int bestC = 1;
        for (int c = 1; c <= blocks.Count; c++) {
            int r = (blocks.Count + c - 1) / c;
            var colW = new double[c]; var rowH = new double[r];
            for (int i = 0; i < blocks.Count; i++) { var b = bx[i]; colW[i % c] = Math.Max(colW[i % c], b[2] - b[0]); rowH[i / c] = Math.Max(rowH[i / c], b[3] - b[1]); }
            double w = colW.Sum() + gx * (c - 1), h = rowH.Sum() + gy * (r - 1) + titleH + titleGap;
            foreach (bool land in new[] { false, true }) {
                double ratio = land ? 11.0 / 8.5 : 8.5 / 11.0;   // width / height
                double m = 0.04 * Math.Max(w, h);             // margin inside the frame
                double FW = Math.Max(w + 2 * m, (h + 2 * m) * ratio), FH = FW / ratio;
                double fill = w * h / (FW * FH);
                if (fill > bestFill + 1e-9) { bestFill = fill; bestC = c; bestW = w; bestH = h; fW = FW; fH = FH; }
            }
        }
        {
            int c = bestC, r = (blocks.Count + c - 1) / c;
            var colW = new double[c]; var rowH = new double[r];
            for (int i = 0; i < blocks.Count; i++) { var b = bx[i]; colW[i % c] = Math.Max(colW[i % c], b[2] - b[0]); rowH[i / c] = Math.Max(rowH[i / c], b[3] - b[1]); }
            double ox = (fW - bestW) / 2, top = fH - (fH - bestH) / 2;   // content centred in the frame
            res.Add(Poly("REF", new List<Pt> { new Pt(0, 0), new Pt(fW, 0), new Pt(fW, fH), new Pt(0, fH) }));
            if (hasTitle) {
                double tH = Math.Min(titleH, 0.95 * bestW / Math.Max(1, Visible(title).Length * CharW));   // title fits the drawing's width
                res.Add(Text("REF", fW / 2, top - titleH, tH, 0, title));
            }
            double y = top - titleH - titleGap;
            for (int ri = 0; ri < r; ri++) {
                double x = ox;
                for (int ci = 0; ci < c; ci++) {
                    int i = ri * c + ci; if (i >= blocks.Count) break;
                    var b = bx[i];
                    res.AddRange(MoveEnts(blocks[i], x - b[0], y - b[3]));
                    x += colW[ci] + gx;
                }
                y -= rowH[ri] + gy;
            }
        }
        return res;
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
        var layerList = new List<string> { cutL, penL, "REF" }; var colorList = new List<int> { 1, 3, 8 };   // CUT red, PEN bright green, REF grey
        foreach (var ln in ents.Concat(ents.Where(q => q.Block != null).SelectMany(q => q.Block)).Select(q => q.Layer).Distinct())
            if (ln != null && !layerList.Contains(ln)) { layerList.Add(ln); colorList.Add(LayerColor.ContainsKey(ln) ? LayerColor[ln] : 7); }
        var layers = layerList.ToArray(); var colors = colorList.ToArray();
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
                G(sb, 0, "INSERT"); G(sb, 8, e.Layer ?? cutL); G(sb, 2, blockName[e]);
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
        var pts = ents.SelectMany(e => e.Pts).ToList();
        foreach (var e in ents.Where(q => q.Kind == "TEXT" && Math.Abs(q.Rot % 180) < 1e-6)) {   // horizontal text: its width too
            double hw = Visible(e.Text).Length * 0.6 * e.H / 2;
            pts.Add(new Pt(e.Pts[0].X - hw, e.Pts[0].Y)); pts.Add(new Pt(e.Pts[0].X + hw, e.Pts[0].Y + e.H));
        }
        var b = Box(pts); double pad = 2;
        double w = b[2] - b[0] + 2 * pad, h = b[3] - b[1] + 2 * pad, top = b[3] + pad;
        var sb = new StringBuilder();
        sb.Append("<svg xmlns='http://www.w3.org/2000/svg' viewBox='" + F(b[0] - pad) + " 0 " + F(w) + " " + F(h) + "' style='width:100%;max-height:70vh;background:#fff;border:1px solid #ccc'>");
        foreach (var e in ents) {
            string col = HexColor.ContainsKey(e.Layer) ? HexColor[e.Layer] : (e.Layer == cutL ? "#c00" : (e.Layer == "REF" ? "#999" : "#00c000"));
            if (e.Kind == "LINE" && HexColor.ContainsKey(e.Layer)) {
                sb.Append("<line stroke='" + col + "' stroke-width='0.3' x1='" + F(e.Pts[0].X) + "' y1='" + F(top - e.Pts[0].Y) + "' x2='" + F(e.Pts[1].X) + "' y2='" + F(top - e.Pts[1].Y) + "'/>");
                continue;
            }
            if (e.Kind == "POLY") {
                sb.Append("<polygon fill='none' stroke='" + col + "' stroke-width='0.12' points='");
                foreach (var p in e.Pts) sb.Append(F(p.X) + "," + F(top - p.Y) + " ");
                sb.Append("'/>");
            } else if (e.Kind == "LINE") {
                sb.Append("<line stroke='" + col + "' stroke-width='0.08' x1='" + F(e.Pts[0].X) + "' y1='" + F(top - e.Pts[0].Y) + "' x2='" + F(e.Pts[1].X) + "' y2='" + F(top - e.Pts[1].Y) + "'/>");
            } else if (e.Kind == "TEXT") {
                double x = e.Pts[0].X, y = top - e.Pts[0].Y;
                // splice labels use a naturally wide font (Verdana) so the text comes out about as wide as the arrow,
                // without stretching; headings and the rest stay Arial
                bool lbl = !(e.Layer == cutL || e.Layer == "REF" || HexColor.ContainsKey(e.Layer));
                sb.Append("<text fill='" + col + "' font-family='" + (lbl ? "Verdana, Arial" : "Arial") + "' font-size='" + F(e.H) + "' text-anchor='middle' x='" + F(x) + "' y='" + F(y) + "' transform='rotate(" + F(-e.Rot) + " " + F(x) + " " + F(y) + ")'>" + Html(e.Text) + "</text>");
            }
        }
        sb.Append("</svg>");
        return sb.ToString();
    }

    // ---------- strip pattern ----------
    // Strips laid across the fibres (along n), pitch = roll - overlap. Splices sit at centre + h + k*pitch
    // (0 <= h < pitch). Every strip between two splices is the full roll width.
    // h < 0 -> the default h0: the plain centred layout, symmetric about the panel centre line.
    // A staggered ply uses another h: the whole strip pattern is shifted across the fibres.
    public class Pat {
        public double nx, ny, cmin, cmax, roll, ov, pitch, h, h0;
        public double minEnd = double.PositiveInfinity, minGap = double.PositiveInfinity;
        public List<double> los = new List<double>(), his = new List<double>();   // each strip's span (n-coordinate)
        public List<double> seams = new List<double>();   // splice centre lines (n-coordinate)
    }
    static Pat MakePat(double L, double W, double roll, double ov, double ang, double h) {
        var P = new Pat(); P.roll = roll; P.ov = ov; P.pitch = roll - ov;
        double th = ang * Math.PI / 180, nx = Math.Cos(th), ny = Math.Sin(th);
        if (nx < -1e-9 || (Math.Abs(nx) <= 1e-9 && ny < 0)) { nx = -nx; ny = -ny; }   // number left -> right
        P.nx = nx; P.ny = ny;
        var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
        P.cmin = rect.Min(p => nx * p.X + ny * p.Y); P.cmax = rect.Max(p => nx * p.X + ny * p.Y);
        double ext = P.cmax - P.cmin, pit = P.pitch, sc = (P.cmin + P.cmax) / 2;
        int n0 = ext <= roll + 1e-9 ? 1 : (int)Math.Ceiling((ext - roll) / pit - 1e-9) + 1;
        P.h0 = n0 % 2 == 1 ? pit / 2 : 0;
        if (h < 0) h = P.h0;
        h = ((h % pit) + pit) % pit;
        P.h = h;
        if (n0 > 1) {
            int kmax = (int)Math.Ceiling(ext / pit) + 2;
            for (int k = -kmax; k <= kmax; k++) { double s = sc + h + k * pit; if (s > P.cmin + 1e-9 && s < P.cmax - 1e-9) P.seams.Add(s); }
        }
        int m = P.seams.Count;
        if (m == 0) { P.los.Add(sc - roll / 2); P.his.Add(sc + roll / 2); return P; }
        P.his.Add(P.seams[0] + ov / 2); P.los.Add(P.his[0] - roll);
        for (int i = 0; i + 1 < m; i++) { P.los.Add(P.seams[i] - ov / 2); P.his.Add(P.seams[i + 1] + ov / 2); P.minGap = Math.Min(P.minGap, P.seams[i + 1] - P.seams[i]); }
        P.los.Add(P.seams[m - 1] - ov / 2); P.his.Add(P.seams[m - 1] - ov / 2 + roll);
        P.minEnd = Math.Min(P.seams[0] - P.cmin, P.cmax - P.seams[m - 1]) + ov / 2;
        return P;
    }
    static double Wrap(double x, double p) { double y = ((x % p) + p) % p; return y > p / 2 ? y - p : y; }   // -> (-p/2, p/2]
    // how far the staggered layout is shifted from the centred one
    static double Shift(Pat P) { return Wrap(P.h - P.h0, P.pitch); }
    static bool Staggered(Pat P) { return P.seams.Count > 0 && Math.Abs(Shift(P)) > 1e-6; }
    static string StagDesc(Pat P) { return "strips shifted " + Math.Abs(Shift(P)).ToString("0.00", IC) + " in from centred"; }
    static string PatDesc(Pat P) {
        if (P.seams.Count == 0) return "one strip, no splices";
        if (!Staggered(P)) return "centred (symmetric about the panel centre line)";
        return "strip pattern shifted " + Math.Abs(Shift(P)).ToString("0.00", IC) + " in across the fibres from centred (staggered)";
    }
    // evenly spaced staggering: same-angle plies shifted in equal steps of the strip pitch (set per run)
    public static bool Even = false;
    // the first ply of each direction starts centred (otherwise it may move too, for bigger pieces) (set per run)
    public static bool StartCentred = true;
    // make the craft paper template nests (off when no template DXF is wanted - they are the slow part)
    public static bool DoTemplates = true;
    // quick layout check: stagger + rule check only, no files (set per run)
    public static bool OverlayOnly = false;
    // progress lines for the window ("PROGRESS step of total message"), written straight away while working
    public static bool ShowProgress = false;
    static void Progress(int k, int tot, string msg) {
        if (!ShowProgress) return;
        Console.Out.WriteLine("PROGRESS " + k + " " + tot + " " + msg); Console.Out.Flush();
    }
    // a ply's splice pieces with the fibres horizontal - the same pieces Run makes (used to nest templates early)
    static List<List<Pt>> PiecesOf(double L, double W, double roll, double ov, double ang, double h) {
        var P = MakePat(L, W, roll, ov, ang, h);
        var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
        double phi = 90 + ang; while (phi > 90) phi -= 180; while (phi <= -90) phi += 180;
        Pt nf = RotP(new Pt(P.nx, P.ny), -phi);
        var res = new List<List<Pt>>();
        for (int k = 0; k < P.los.Count; k++) {
            double lo = P.los[k], hi = P.his[k];
            var poly = Clean(ClipHalf(ClipHalf(rect, P.nx, P.ny, lo, true), P.nx, P.ny, hi, false));
            if (poly.Count < 3 || Math.Abs(Area(poly)) < 1e-6) continue;
            var flat = RotL(poly, -phi);
            double yb = Math.Min(lo * nf.Y, hi * nf.Y);
            var norm = Move(flat, -Box(flat)[0], -yb);
            res.Add(norm.Select(p => new Pt(p.X, Math.Max(0, Math.Min(roll, p.Y)))).ToList());
        }
        return res;
    }
    static Pt[] Chord(List<Pt> rect, double nx, double ny, double cs) {
        var hits = new List<Pt>();
        for (int j = 0; j < rect.Count; j++) {
            Pt a = rect[j], b = rect[(j + 1) % rect.Count];
            double da = nx * a.X + ny * a.Y - cs, db = nx * b.X + ny * b.Y - cs;
            if (Math.Abs(da - db) < 1e-12) continue;
            double t = da / (da - db);
            if (t < -1e-9 || t > 1 + 1e-9) continue;
            var p = new Pt(a.X + t * (b.X - a.X), a.Y + t * (b.Y - a.Y));
            if (hits.All(q => Dist(q, p) > 1e-6)) hits.Add(p);
        }
        return (hits.Count == 2 && Dist(hits[0], hits[1]) > 1e-6) ? new Pt[] { hits[0], hits[1] } : null;
    }
    static List<Pt[]> Segs(Pat P, double L, double W) {
        var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
        var r = new List<Pt[]>();
        foreach (var s in P.seams) { var c = Chord(rect, P.nx, P.ny, s); if (c != null) r.Add(c); }
        return r;
    }
    static double Cross(Pt o, Pt a, Pt b) { return (a.X - o.X) * (b.Y - o.Y) - (a.Y - o.Y) * (b.X - o.X); }
    static double SegSeg(Pt[] s, Pt[] t) {
        double d1 = Cross(s[0], s[1], t[0]), d2 = Cross(s[0], s[1], t[1]), d3 = Cross(t[0], t[1], s[0]), d4 = Cross(t[0], t[1], s[1]);
        if (((d1 > 1e-12 && d2 < -1e-12) || (d1 < -1e-12 && d2 > 1e-12)) && ((d3 > 1e-12 && d4 < -1e-12) || (d3 < -1e-12 && d4 > 1e-12))) return 0;
        return Math.Min(Math.Min(SegDist(t[0], s[0], s[1]), SegDist(t[1], s[0], s[1])), Math.Min(SegDist(s[0], t[0], t[1]), SegDist(s[1], t[0], t[1])));
    }
    static double MinDist(List<Pt[]> a, List<Pt[]> b) {
        double d = double.PositiveInfinity;
        foreach (var s in a) foreach (var t in b) d = Math.Min(d, SegSeg(s, t));
        return d;
    }
    // narrowest width of a convex piece over all turns (it is reached with one edge lying flat)
    static double MinWidth(List<Pt> p) {
        double best = double.PositiveInfinity;
        for (int i = 0; i < p.Count; i++) {
            Pt a = p[i], b = p[(i + 1) % p.Count]; double len = Dist(a, b); if (len < 1e-9) continue;
            double m = 0; foreach (var v in p) m = Math.Max(m, Math.Abs(Cross(a, b, v)) / len);
            best = Math.Min(best, m);
        }
        return best;
    }
    // how many splices of this layout are too wide for the craft paper sheet whichever way they are turned
    static int TooWideForPaper(Pat P, double L, double W) {
        var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
        double usable = TemplateH - 2 * TemplateMargin; int n = 0;
        for (int k = 0; k < P.los.Count; k++) {
            var poly = Clean(ClipHalf(ClipHalf(rect, P.nx, P.ny, P.los[k], true), P.nx, P.ny, P.his[k], false));
            if (poly.Count >= 3 && MinWidth(poly) > usable + 1e-6) n++;
        }
        return n;
    }
    static double AngDiff(double a, double b) { double d = ((a - b) % 180 + 180) % 180; return Math.Min(d, 180 - d); }

    // splice rules (fixed)
    const double SameDirTol = 15, StaggerButt = 3.0, StaggerLap = 6.0, InPlyLap = 24.0, MinEnd = 3.0;
    // smallest distance between splices of same-direction plies with fewer than 6 plies between (set per run; default 1.5 in)
    public static double SuperDist = 1.5;
    const int MinPliesBetween = 6;

    // ---------- main ----------
    public static string Run(double L, double W, double roll, double ang, string ply, string outDir,
                             double textH, double gap, string cutL, string penL, bool write, double ov, double h) {
        Log.Clear();
        Directory.CreateDirectory(outDir);
        var P = MakePat(L, W, roll, ov, ang, h);
        double nx = P.nx, ny = P.ny;                                  // normal to fibre (fibre = (-sin, cos))
        var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
        int count = P.los.Count;
        double extent = P.cmax - P.cmin;

        double phi = 90 + ang;                                        // fibre direction, made readable
        while (phi > 90) phi -= 180; while (phi <= -90) phi += 180;
        Pt nf = RotP(new Pt(nx, ny), -phi);

        string angTxt = (ang > 0 ? "+" : "") + ang.ToString("0.##", IC);
        string l1 = "Ply " + ply + " (" + angTxt + "%%d)";
        string fbase = Path.Combine(outDir, "Ply" + ply + "_" + angTxt + "deg");

        Log.AppendLine("Panel " + F(W) + " x " + F(L) + " in, roll " + F(roll) + " in, Ply " + ply + " at " + angTxt + " deg (0 deg = vertical, CCW +)");
        Log.AppendLine("Panel width across fibres = " + extent.ToString("0.000", IC) + " in -> " + count + " x " + F(roll) + " in strips, " +
                       (ov > 0 ? F(ov) + " in overlap splices (strip pitch " + F(roll - ov) + " in)" : "butt splices") +
                       "; " + PatDesc(P));

        var panelEnts = new List<Ent>();
        var panelLevel = new List<Ent>();   // the same panel, every label's text level (arrows still along the fibres)
        var flats = new List<List<Pt>>(); var names = new List<string>();
        var html = new StringBuilder(); var splHtml = new StringBuilder();
        var rowsInPanel = new List<List<Ent>>(); var rowsHoriz = new List<List<Ent>>(); var rowNames = new List<string>();
        for (int k = 0; k < count; k++) {
            double lo = P.los[k], hi = P.his[k];
            var poly = Clean(ClipHalf(ClipHalf(rect, nx, ny, lo, true), nx, ny, hi, false));
            if (poly.Count < 3 || Math.Abs(Area(poly)) < 1e-6) continue;
            string l2 = "Splice " + (k + 1);
            var inPanel = new List<Ent> { Poly(cutL, poly) };
            inPanel.AddRange(RotEnts(MakeLabel(RotL(poly, -phi), l1, l2, textH, penL, l2 + " (panel)"), phi));
            panelEnts.AddRange(inPanel);
            panelLevel.Add(Poly(cutL, poly));
            { bool keepArrow = LabelArrow; LabelArrow = false;   // the level-text copy has no arrow
              panelLevel.AddRange(MakeLabel(poly, l1, l2, textH, penL, l2 + " (panel, level text)")); LabelArrow = keepArrow; }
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
            nestEnts.AddRange(TurnedLabel(flats[order[i]], nest[i], l1, names[order[i]], textH, penL, names[order[i]] + " (nest)"));
        }
        nestEnts.Add(Text("REF", len / 2, roll + 1.5, 1.5, 0, l1 + "  -  roll length " + len.ToString("0.00", IC) + " in (" + (len / 12).ToString("0.00", IC) + " ft)"));
        Log.AppendLine("Nest order along roll: " + string.Join(", ", order.Select(i => names[i]).ToArray()) +
                       "; roll length used = " + len.ToString("0.00", IC) + " in (" + (len / 12).ToString("0.00", IC) + " ft), part gap " + F(gap) + " in");

        // ---- craft paper template nesting for this ply ----
        double sheetL = 0; string tInfo;
        var tmplEnts = new List<Ent>();
        if (DoTemplates) {
            tmplEnts = TemplateSheet(flats, flats.Select(f => l1).ToList(), names, textH, cutL, penL, false, out sheetL, out tInfo);
            Log.AppendLine("Craft paper template nesting: " + tInfo);
        }
        LastFlats = flats; LastNames = names; LastL1 = l1;

        // ---- DXF sections: panel (+ one-piece copy), roll nest, template nest, individual splices ----
        double sp = 10, th2 = 1.5;
        var all = new List<Ent>();
        double cursor = 0;                                            // top of next item (builds downward)
        Func<List<Ent>, double[]> boxOf = ents => Box(ents.SelectMany(e => e.Pts).ToList());
        Action<List<Ent>, double, string> place = (ents, x0, heading) => {
            var bb = boxOf(ents);
            all.Add(Text("REF", x0 + (bb[2] - bb[0]) / 2, cursor - th2, th2, 0, heading));
            all.AddRange(MoveEnts(ents, x0 - bb[0], cursor - th2 - 2 - bb[3]));
        };
        Action<double> down = hgt => { cursor -= th2 + 2 + hgt + sp; };
        Action newSection = () => { all = new List<Ent>(); cursor = 0; };

        var nestNoTitle = nestEnts.Where(e => !(e.Kind == "TEXT" && e.Layer == "REF")).ToList();
        var panelNoTitle = panelEnts.Where(e => !(e.Kind == "TEXT" && e.Layer == "REF")).ToList();
        LastPrintPanel = panelNoTitle; LastPrintNest = nestNoTitle; LastPrintPanelLevel = panelLevel;
        place(panelNoTitle, 0, "PANEL - " + l1 + " - " + F(W) + " x " + F(L) + " in, " + flats.Count + " splices");
        // one-piece copy of the panel beside it: outer outline once + each splice seam once (no doubled lines)
        // + the splice labels, all in one DXF block so it selects and moves as a single object
        var blk = new List<Ent> { Poly(cutL, rect) };
        // interior strip edges: one line per butt seam, two lines (both edges of the overlap band) per overlap seam
        var edges = new List<double>();
        for (int k = 0; k < count; k++) {
            if (k > 0) edges.Add(P.los[k]);
            if (k < count - 1) edges.Add(P.his[k]);
        }
        var uniq = new List<double>();
        foreach (var e in edges) if (uniq.All(q => Math.Abs(q - e) > 1e-6)) uniq.Add(e);
        foreach (var cs in uniq) {
            var ch = Chord(rect, nx, ny, cs);
            if (ch != null) blk.Add(Line(cutL, ch[0].X, ch[0].Y, ch[1].X, ch[1].Y));
        }
        blk.AddRange(panelEnts.Where(e => e.Layer == penL));
        var ins = new Ent(); ins.Kind = "INSERT"; ins.Layer = cutL; ins.Text = "PANEL_PLY" + ply + "_ONE_PIECE"; ins.Block = blk;
        ins.Pts = new List<Pt> { new Pt(0, 0), new Pt(0, 0), new Pt(L, W) };
        place(new List<Ent> { ins }, L + 15, "PANEL, ONE PIECE - " + l1 + " - " + F(W) + " x " + F(L) + " in");
        if (panelLevel.Count > 0) place(panelLevel, 2 * (L + 15), "PANEL, TEXT LEVEL - " + l1 + " - " + F(W) + " x " + F(L) + " in, " + flats.Count + " splices");
        var secPanel = all;

        newSection();
        place(nestNoTitle, 0, "ROLL NEST - " + F(roll) + " in roll - length " + len.ToString("0.00", IC) + " in");
        var secRoll = all;

        newSection();
        if (tmplEnts.Count > 0) place(tmplEnts, 0, "CRAFT PAPER TEMPLATE NESTING - " + l1 + " - sheet " + F(TemplateH) + " x " + sheetL.ToString("0.00", IC) + " in");
        var secTmpl = all;

        // individual splices, one row each: as in the panel | fibres horizontal
        newSection();
        double colW = rowsInPanel.Count == 0 ? 0 : rowsInPanel.Max(r => { var b = boxOf(r); return b[2] - b[0]; });
        for (int k = 0; k < rowsInPanel.Count; k++) {
            place(rowsInPanel[k], 0, rowNames[k].ToUpperInvariant() + " - " + l1 + " - as in the panel");
            place(rowsHoriz[k], colW + 15, rowNames[k].ToUpperInvariant() + " - " + l1 + " - fibres horizontal");
            var b1 = boxOf(rowsInPanel[k]); var b2 = boxOf(rowsHoriz[k]);
            down(Math.Max(b1[3] - b1[1], b2[3] - b2[1]));
        }
        var secSpl = all;

        LastSecs = new List<Ent>[] { secPanel, secRoll, secTmpl, secSpl };
        LastTitle = l1; LastLen = len; LastCount = flats.Count; LastSheetL = sheetL;
        LastSegs = Segs(P, L, W); LastPat = P;
        LastPanelSvg = Svg(panelEnts, cutL); LastNestSvg = Svg(nestEnts, cutL); LastTmplSvg = tmplEnts.Count > 0 ? Svg(tmplEnts, cutL) : "";
        LastSplSvg = secSpl.Count > 0 ? Svg(secSpl, cutL) : "";
        if (!write) return Log.ToString();
        WriteDxf(fbase + "_All.dxf", Stack(LastSecs.ToList(), 20), cutL, penL);

        html.Append("<!DOCTYPE html><html><head><meta charset='utf-8'><title>" + Html(l1) + "</title></head><body style='font-family:Arial;margin:16px'>");
        html.Append("<h2>Panel</h2>" + LastPanelSvg + "<h2>Roll nest</h2>" + LastNestSvg + "<h2>Craft paper template nesting</h2>" + LastTmplSvg);
        html.Append("<pre>" + Log.ToString() + "</pre></body></html>");
        File.WriteAllText(fbase + "_Preview.html", html.ToString(), new UTF8Encoding(false));
        return Log.ToString();
    }

    // stack drawings top to bottom with a gap between them (each keeps its own x)
    static List<Ent> Stack(List<List<Ent>> parts, double gapY) {
        var r = new List<Ent>(); double cur = 0;
        foreach (var p in parts) {
            if (p == null || p.Count == 0) continue;
            var b = Box(p.SelectMany(e => e.Pts).ToList());
            r.AddRange(MoveEnts(p, -b[0], cur - b[3]));
            cur -= (b[3] - b[1]) + gapY;
        }
        return r;
    }

    // craft paper template sheet
    // extra DXF layers (overlay, one per ply): DXF colour number and preview colour
    static Dictionary<string, int> LayerColor = new Dictionary<string, int>();
    static Dictionary<string, string> HexColor = new Dictionary<string, string>();

    public static double TemplateH = 48, TemplateMargin = 2.5, TemplateGap = 1, TemplateMaxL = 215;

    static List<Ent> LastPrintPanel, LastPrintNest, LastPrintPanelLevel;
    static List<Ent>[] LastSecs; static string LastTitle, LastPanelSvg, LastNestSvg, LastTmplSvg, LastSplSvg; static double LastLen, LastSheetL; static int LastCount;
    static List<Pt[]> LastSegs; static Pat LastPat;
    static List<List<Pt>> LastFlats; static List<string> LastNames; static string LastL1;

    // ---------- several plies of one laminate (stacking order as given) -> one combined DXF + one combined HTML preview ----------
    public static string RunMany(double L, double W, double roll, string[] plies, double[] angs, string outDir,
                                 double textH, double gap, string cutL, string penL, string material, double overlap, string[] dxfSel, string[] prevSel, string panelName, string staggerMode, bool startCentred, double minStagger, double minSpacing) {
        Even = staggerMode == "Even"; StartCentred = startCentred;
        DoTemplates = dxfSel.Any(s => (s ?? "").ToUpperInvariant().Contains('T'));
        Directory.CreateDirectory(outDir);
        List<Ent> entsA = null;
        panelName = (panelName ?? "").Trim();
        bool fab = material.Equals("Fabric", StringComparison.OrdinalIgnoreCase);
        string mat = fab ? "Fabric" : "Tape";
        double ov = fab ? overlap : 0;
        // minimum stagger between adjacent same-direction plies (default 3 in Tape, 6 in Fabric) and minimum spacing
        // for same-direction plies with fewer than 6 plies between (default 1.5 in) - both can be set by the user
        double stagger = minStagger > 0 ? minStagger : (fab ? StaggerLap : StaggerButt);
        SuperDist = minSpacing > 0 ? minSpacing : 1.5;
        // DXF files (one per kind, every chosen ply stacked top to bottom): Panel, Roll, Template, Splices.
        // Per ply, dxfSel[i] / prevSel[i] hold the letters of the parts wanted: P R T S.
        const string codes = "PRTS";
        Func<string, int, bool> has = (sel, s) => (sel ?? "").ToUpperInvariant().IndexOf(codes[s]) >= 0;
        var printBlocks = new List<List<Ent>>(); var printBlocksLevel = new List<List<Ent>>();
        var allS = new List<Ent>[4]; var curS = new double[4];
        for (int s = 0; s < 4; s++) allS[s] = new List<Ent>();
        var body = new StringBuilder(); var log = new StringBuilder(); var toc = new StringBuilder();
        var checks = new List<KeyValuePair<bool, string>>();
        var segsOf = new List<Pt[]>[plies.Length]; var patOf = new Pat[plies.Length];
        double hh = 3, sp = 30, totalLen = 0; bool anyPrev = false;
        var flatsOf = new List<List<Pt>>[plies.Length]; var namesOf = new List<string>[plies.Length]; var l1Of = new string[plies.Length];
        Func<int, string> nm = k => "Ply " + plies[k] + " (" + (angs[k] > 0 ? "+" : "") + angs[k].ToString("0.##", IC) + "&#176;)";
        log.AppendLine("Material: " + mat + (fab ? ", " + F(ov) + " in overlap splices" : ", butt splices (edge-to-edge)") + "; plies in stacking order as entered");
        log.AppendLine("Rules: adjacent same-direction plies' splices at least " + F(stagger) + " in apart; same-direction plies with fewer than " +
                       MinPliesBetween + " plies between: more than " + F(SuperDist) + " in apart" + (fab ? "; splices within a ply at least " + F(InPlyLap) + " in apart" : ""));
        log.AppendLine("First ply of each direction: " + (StartCentred ? "starts centred" : "free to move for bigger pieces"));
        log.AppendLine("Stagger between adjacent same-direction plies: at least " + F(stagger) + " in; staggered plies are placed to balance the " +
                       "biggest narrowest piece against splices as close to midway between the nearby same-direction plies' splices as possible");
        log.AppendLine("Staggering: " + (Even ? "EVENLY SPACED - plies at the same angle have their strip patterns shifted by equal steps (strip pitch / " +
                                "number of those plies), so their splices are evenly spaced when overlaid"
                       : "BEST PIECES - a staggered ply's whole strip pattern is shifted across the fibres (all strips full roll width)"));
        log.AppendLine();

        // ================= stagger planning =================
        Func<int, List<int>> sameOf = i => Enumerable.Range(0, i).Where(j => AngDiff(angs[i], angs[j]) <= SameDirTol + 1e-9).ToList();
        Func<Pat, double> narrow = P => P.seams.Count == 0 ? P.cmax - P.cmin : Math.Min(P.minEnd, P.minGap + ov);

        // stagger for ply i, given the earlier plies' layouts (patOf / segsOf): keep the centred layout if it meets the
        // rules, otherwise the best position found on a grid of this step (plus exact positions next to parallel splices)
        Func<int, double, double> chooseH = (i, step) => {
            var same = sameOf(i);
            int adj = same.Count > 0 ? same.Max() : -1;
            Func<int, double> reqOf = j => j == adj ? stagger : (i - j - 1 < MinPliesBetween ? SuperDist + 0.01 : 0);
            var p0 = MakePat(L, W, roll, ov, angs[i], -1);
            double endMin = Math.Min(MinEnd, p0.minEnd);
            Func<double, double> pen = d => {
                var P = MakePat(L, W, roll, ov, angs[i], d); double s = 0;
                if (P.minEnd < endMin - 1e-9) s += endMin - P.minEnd;                       // no sliver end splices (< 3 in)
                if (same.Count == 0) return s;
                var sg = Segs(P, L, W);
                foreach (int j in same) {
                    double rq = reqOf(j); if (rq <= 0 || segsOf[j] == null) continue;
                    double m = MinDist(sg, segsOf[j]);
                    if (m < rq - 1e-6) s += rq - m + 0.01;
                }
                return s;
            };
            if (same.Count == 0 || p0.seams.Count == 0 || pen(p0.h0) <= 0) return p0.h0;
            double pit = p0.pitch, sc = (p0.cmin + p0.cmax) / 2;
            var cands = new List<double>();
            for (double d = 0; d < pit - 1e-9; d += step) cands.Add(Math.Round(d / step) * step);   // shifts 0 .. pitch
            foreach (int j in same) {
                if (AngDiff(angs[i], angs[j]) > 1e-6 || patOf[j] == null) continue;   // exact positions for parallel splices
                foreach (var sj in patOf[j].seams) foreach (var rq in new double[] { stagger, SuperDist + 0.01 })
                    foreach (var sg in new double[] { -1, 1 })
                        cands.Add((((sj - sc + sg * rq) % pit) + pit) % pit);
            }
            Func<double, double> dist0 = d => Math.Abs(Wrap(d - p0.h0, pit));
            cands = cands.Select(d => Math.Round(d, 9)).Distinct().ToList();
            // nearby same-direction plies whose splices this ply should sit between (adjacent + fewer than 6 between)
            var near = same.Where(j => reqOf(j) > 0 && segsOf[j] != null && segsOf[j].Count > 0).ToList();
            // among layouts meeting every rule: pieces that fit the paper, fewest splices, then balance two goals
            // (inches): w = narrowest piece, c = distance to the nearest splice of those plies (largest = midway);
            // maximise the smaller of the two, then their sum, then the smallest move
            var ok = cands.Where(d => pen(d) <= 0).Select(d => { var P = MakePat(L, W, roll, ov, angs[i], d);
                         var sgd = Segs(P, L, W);
                         double c = near.Count == 0 ? 0 : near.Min(j => MinDist(sgd, segsOf[j]));
                         double w = narrow(P);
                         return new { d, big = TooWideForPaper(P, L, W), n = P.seams.Count, m = Math.Round(Math.Min(w, c) / 0.05) * 0.05, s = Math.Round(w + c, 2) }; })
                         .OrderBy(q => q.big).ThenBy(q => q.n).ThenByDescending(q => q.m).ThenByDescending(q => q.s).ThenBy(q => dist0(q.d)).ToList();
            if (ok.Count > 0) return ok[0].d;
            return cands.OrderBy(d => pen(d)).ThenBy(d => dist0(d)).First();
        };

        // how good a set of plies is (lower is better, compared in order): rules not met, splices too wide for the
        // template paper, number of splices, then the narrowest piece of the set and the sum of each ply's narrowest
        // piece (both as large as possible). Uses the layouts in patOf / segsOf; rules against earlier plies.
        Func<List<int>, double[]> setScore = mem => {
            int fails = 0, big = 0, spl = 0; double minW = double.PositiveInfinity, sumW = 0;
            foreach (int i in mem) {
                var P = patOf[i]; if (P == null) continue;
                big += TooWideForPaper(P, L, W); spl += P.seams.Count;
                double w = narrow(P); minW = Math.Min(minW, w); sumW += w;
                if (P.seams.Count == 0) continue;
                if (fab && !double.IsInfinity(P.minGap) && P.minGap < InPlyLap - 1e-6) fails++;
                var same = sameOf(i).Where(j => patOf[j] != null).ToList(); int adj = same.Count > 0 ? same.Max() : -1;
                foreach (int j in same) {
                    if (segsOf[j].Count == 0) continue;
                    double d = MinDist(segsOf[i], segsOf[j]);
                    if (j == adj) { if (d < stagger - 1e-6) fails++; }
                    else if (i - j - 1 < MinPliesBetween && d <= SuperDist + 1e-6) fails++;
                }
            }
            return new double[] { fails, big, spl, -Math.Round(minW / 0.05) * 0.05, -Math.Round(sumW, 2) };
        };
        Func<double[], double[], bool> better = (a, b) => {
            if (b == null) return true;
            for (int z = 0; z < a.Length; z++) { if (a[z] < b[z] - 1e-9) return true; if (a[z] > b[z] + 1e-9) return false; }
            return false;
        };
        Action<int, double> setPat = (i, h) => { patOf[i] = MakePat(L, W, roll, ov, angs[i], h); segsOf[i] = Segs(patOf[i], L, W); };
        // groups of plies whose splices run the same way (within 15 deg, linked), in stacking order
        var famOf = Enumerable.Repeat(-1, plies.Length).ToArray(); var fams = new List<List<int>>();
        for (int i = 0; i < plies.Length; i++) {
            if (famOf[i] >= 0) continue;
            var fl = new List<int> { i }; famOf[i] = fams.Count;
            for (int q = 0; q < fl.Count; q++)
                for (int j = 0; j < plies.Length; j++)
                    if (famOf[j] < 0 && AngDiff(angs[fl[q]], angs[j]) <= SameDirTol + 1e-9) { famOf[j] = fams.Count; fl.Add(j); }
            fl.Sort(); fams.Add(fl);
        }

        // ---- plan the stagger of every ply: even = evenly spaced mode, free = the first ply needn't stay centred ----
        var evenTxt = new string[plies.Length];
        Func<bool, bool, double[]> plan = (even, free) => {
            for (int i = 0; i < plies.Length; i++) { patOf[i] = null; segsOf[i] = null; evenTxt[i] = null; }
            var H = Enumerable.Repeat(double.NaN, plies.Length).ToArray();
            if (even) {
                // plies at the same angle (0 and 180 the same) share the strip pitch out in equal steps; each next ply
                // takes the free step furthest from the ply before it (then from all the others). With "free", the
                // whole set (first ply too) is slid to where the pieces come out best, keeping the equal steps.
                var groups = Enumerable.Range(0, plies.Length).GroupBy(i => Math.Round(((angs[i] % 180) + 180) % 180, 6) % 180);
                foreach (var g in groups) {
                    var mem = g.ToList(); int k = mem.Count; if (k < 2) continue;
                    var p00 = MakePat(L, W, roll, ov, angs[mem[0]], -1); double pit = p00.pitch, stepE = pit / k;
                    foreach (int i in mem) setPat(i, p00.h0);
                    bool needed = p00.seams.Count > 0 && setScore(mem)[0] > 0;   // only when staggering is needed
                    foreach (int i in mem) { patOf[i] = null; segsOf[i] = null; }
                    if (!needed) continue;
                    var slot = new int[k]; var freeS = Enumerable.Range(1, k - 1).ToList(); slot[0] = 0;
                    Func<int, int, int> cd = (a, b) => Math.Min(((a - b) % k + k) % k, ((b - a) % k + k) % k);
                    for (int m = 1; m < k; m++) {
                        int prev = slot[m - 1];
                        int pick = freeS.OrderByDescending(s => cd(s, prev))
                                        .ThenByDescending(s => Enumerable.Range(0, m).Min(t => cd(s, slot[t]))).ThenBy(s => s).First();
                        slot[m] = pick; freeS.Remove(pick);
                    }
                    double bestBase = 0; double[] bestSc = null;
                    for (double b = 0; b < (free ? stepE - 1e-9 : 1e-9); b += 0.1) {
                        double bb = Math.Round(b, 6);
                        for (int m = 0; m < k; m++) setPat(mem[m], p00.h0 + bb + slot[m] * stepE);
                        var sc = setScore(mem);
                        if (better(sc, bestSc)) { bestSc = sc; bestBase = bb; }
                    }
                    for (int m = 0; m < k; m++) {
                        H[mem[m]] = p00.h0 + bestBase + slot[m] * stepE; patOf[mem[m]] = null; segsOf[mem[m]] = null;
                        evenTxt[mem[m]] = "step " + slot[m] + " of " + k + " (" + stepE.ToString("0.00", IC) + " in steps" +
                                          (bestBase > 1e-9 ? "; whole set slid " + bestBase.ToString("0.00", IC) + " in for bigger pieces" : "") + ")";
                    }
                }
            }
            for (int i = 0; i < plies.Length; i++) {
                if (double.IsNaN(H[i])) {
                    var fam = fams[famOf[i]];
                    if (free && fam[0] == i && fam.Count > 1) {
                        // the first ply of a direction may move too: try positions for it, place the rest of its
                        // group after it, keep what is best for the whole group
                        var p0 = MakePat(L, W, roll, ov, angs[i], -1); double pit = p0.pitch;
                        var c0 = new List<double> { p0.h0 };
                        for (double d = 0; d < pit - 1e-9; d += 0.5) c0.Add(Math.Round(d, 6));
                        double bestH = p0.h0; double[] bestSc = null;
                        foreach (var h in c0.Distinct()) {
                            setPat(i, h);
                            for (int q = 1; q < fam.Count; q++) setPat(fam[q], double.IsNaN(H[fam[q]]) ? chooseH(fam[q], 0.25) : H[fam[q]]);
                            var sc = setScore(fam).Concat(new[] { Math.Round(Math.Abs(Wrap(h - p0.h0, pit)), 6) }).ToArray();
                            if (better(sc, bestSc)) { bestSc = sc; bestH = h; }
                        }
                        for (int q = 1; q < fam.Count; q++) { patOf[fam[q]] = null; segsOf[fam[q]] = null; }
                        H[i] = bestH;
                    } else H[i] = chooseH(i, 0.05);
                }
                setPat(i, H[i]);
            }
            return H;
        };

        // ---- the rule check for the planned layouts (patOf / segsOf) ----
        Func<List<KeyValuePair<bool, string>>> ruleCheck = () => {
            var res = new List<KeyValuePair<bool, string>>();
            for (int i = 0; i < plies.Length; i++) {
                var P = patOf[i];
                var same = sameOf(i); int adj = same.Count > 0 ? same.Max() : -1;
                if (fab && P.seams.Count > 0) {
                    bool ok = double.IsInfinity(P.minGap) || P.minGap >= InPlyLap - 1e-6;
                    if (double.IsInfinity(P.minGap)) res.Add(new KeyValuePair<bool, string>(true, nm(i) + ": only one splice in the ply"));
                    else res.Add(new KeyValuePair<bool, string>(ok, nm(i) + ": splices in the ply are " + F(Math.Round(P.minGap, 2)) + " in apart, need at least " + F(InPlyLap) + " in" +
                        (ok ? "" : (P.pitch < InPlyLap - 1e-6 ? " - use a roll at least " + F(InPlyLap + ov) + " in wide" : ""))));
                }
                if (P.seams.Count > 0 && same.Count == 0)
                    res.Add(new KeyValuePair<bool, string>(true, nm(i) + ": no earlier ply with splices in the same direction"));
                if (P.seams.Count > 0) foreach (int j in same) {
                    if (segsOf[j].Count == 0) continue;
                    double m = MinDist(segsOf[i], segsOf[j]); int between = i - j - 1;
                    if (j == adj) {
                        bool ok = m >= stagger - 1e-6;
                        res.Add(new KeyValuePair<bool, string>(ok, nm(i) + " vs " + nm(j) + " (adjacent same-direction ply): closest splices " +
                            m.ToString("0.00", IC) + " in apart, need at least " + F(stagger) + " in" +
                            (!ok && AngDiff(angs[i], angs[j]) > 1e-6 ? " - these angles are within " + F(SameDirTol) + " deg of each other but not parallel, " +
                             "so their splices cross: move them further apart in the stack or change an angle" : "")));
                    } else if (between < MinPliesBetween) {
                        bool ok = m > SuperDist + 1e-6;
                        res.Add(new KeyValuePair<bool, string>(ok, nm(i) + " vs " + nm(j) + " (" + between + " plies between, fewer than " + MinPliesBetween +
                            "): closest splices " + m.ToString("0.00", IC) + " in apart, must be more than " + F(SuperDist) + " in" +
                            (!ok && AngDiff(angs[i], angs[j]) > 1e-6 ? " - these angles are within " + F(SameDirTol) + " deg of each other but not parallel, " +
                             "so their splices cross: move them further apart in the stack or change an angle" : "")));
                    }
                }
            }
            return res;
        };

        // ---- plan with the chosen settings; if any rule is not met, try the other ways; if none works, stop ----
        var tries = new List<bool[]> { new[] { Even, !StartCentred }, new[] { Even, true }, new[] { false, !StartCentred }, new[] { false, true } };
        double[] Hs = null; bool rulesOk = false; string usedNote = ""; bool[] bestTr = null;
        foreach (var tr in tries.GroupBy(t => t[0] + "," + t[1]).Select(g => g.First())) {
            var Ht = plan(tr[0], tr[1]);
            var ck = ruleCheck();
            if (Hs == null || ck.Count(c => !c.Key) < checks.Count(c => !c.Key)) { Hs = Ht; checks = ck; bestTr = tr; }
            if (ck.All(c => c.Key)) {
                rulesOk = true; Hs = Ht; checks = ck;
                if (tr[0] != Even || tr[1] != !StartCentred)
                    usedNote = "NOTE: the chosen staggering (" + (Even ? "evenly spaced" : "best pieces") + (StartCentred ? ", plies start centred" : "") +
                               ") could not meet every rule, so this layout uses " + (tr[0] ? "evenly spaced" : "best pieces") +
                               (tr[1] ? " with the first ply free to move" : ", plies starting centred") + " instead.";
                break;
            }
        }
        if (!rulesOk) {   // report the attempt that came closest
            Hs = plan(bestTr[0], bestTr[1]);
            checks = ruleCheck();
        }
        if (usedNote.Length > 0) log.AppendLine(usedNote).AppendLine();
        if (!rulesOk) {
            int nF0 = checks.Count(c => !c.Key);
            log.AppendLine("RESULT: RULES NOT MET - " + nF0 + " splice rule" + (nF0 == 1 ? "" : "s") + " can't be met with these inputs, whichever way the plies are staggered:");
            foreach (var c in checks.Where(c => !c.Key)) log.AppendLine("  FAIL " + c.Value.Replace("&#176;", " deg"));
            log.AppendLine("Change the inputs (roll width, ply angles or stacking order) and try again.");
            if (!OverlayOnly) { log.AppendLine("No files were made."); return log.ToString(); }
            log.AppendLine();
        }

        // progress steps: the layout check, each ply, the craft paper templates, writing the files
        int stepsTot = 1 + plies.Length + (DoTemplates ? 3 : 0) + 1, stepNo = 1;
        Progress(stepNo, stepsTot, "Layout planned and every splice rule checked");
        if (!OverlayOnly && DoTemplates) {
            // nest every ply's craft paper templates now, all plies at the same time on the PC's cores (the slow part);
            // each ply then picks its nest up straight away below
            Progress(++stepNo, stepsTot, "Nesting the craft paper templates (all plies at once)");
            double usableT = TemplateH - 2 * TemplateMargin;
            System.Threading.Tasks.Parallel.For(0, plies.Length, i => {
                List<int> o; List<double> r; double l;
                var pcs = PiecesOf(L, W, roll, ov, angs[i], Hs[i]);
                if (pcs.Count > 0) NestBest(pcs.Select(f => { var b = Box(f); return Move(f, -b[0], -b[1]); }).ToList(), usableT, false, out o, out r, out l);
            });
        }

        for (int i = 0; i < plies.Length; i++) {
            if (!OverlayOnly) Progress(++stepNo, stepsTot, "Ply " + plies[i] + " (" + (angs[i] > 0 ? "+" : "") + angs[i].ToString("0.##", IC) + " deg): splices, roll nest and drawings");
            double best = Hs[i];
            string lg;
            if (OverlayOnly) {   // quick check: only the splice layout, no splice pieces, nests or files
                LastPat = MakePat(L, W, roll, ov, angs[i], best); LastSegs = Segs(LastPat, L, W);
                lg = "Ply " + plies[i] + " at " + (angs[i] > 0 ? "+" : "") + angs[i].ToString("0.##", IC) + " deg: " +
                     LastPat.los.Count + " strips; " + PatDesc(LastPat) + "\r\n";
            } else lg = Run(L, W, roll, angs[i], plies[i], outDir, textH, gap, cutL, penL, false, ov, best);
            segsOf[i] = LastSegs; patOf[i] = LastPat;
            flatsOf[i] = LastFlats; namesOf[i] = LastNames; l1Of[i] = LastL1;
            log.Append(lg);
            if (evenTxt[i] != null) log.AppendLine("  Evenly spaced with the other " + (angs[i] > 0 ? "+" : "") + angs[i].ToString("0.##", IC) + " deg plies: " + evenTxt[i]);
            log.AppendLine();
            if (OverlayOnly) continue;
            if (has(dxfSel[i], 1)) {   // print page blocks: this ply's panel and roll nest side by side under one heading
                // (page 1: the panel as drawn; page 2: the panel with all text level and no arrows)
                Func<List<Ent>, List<Ent>> mk = panel => {
                    var pb = Box(panel.SelectMany(e => e.Pts).ToList()); var nb = Box(LastPrintNest.SelectMany(e => e.Pts).ToList());
                    // panel and roll nest share one bottom line, under the ply's heading only (no captions)
                    double headH = 4, gapX = 15;
                    double pw = pb[2] - pb[0], nw = nb[2] - nb[0], ph = pb[3] - pb[1], nh = nb[3] - nb[1], nx0 = pw + gapX;
                    double bottom = -(headH + 4) - Math.Max(ph, nh);
                    var blk = new List<Ent>();
                    blk.Add(Text("REF", (pw + gapX + nw) / 2, -headH, headH, 0, LastTitle.ToUpperInvariant().Replace("%%D", "%%d")));
                    blk.AddRange(MoveEnts(panel, -pb[0], bottom - pb[1]));
                    blk.AddRange(MoveEnts(LastPrintNest, nx0 - nb[0], bottom - nb[1]));
                    return blk;
                };
                printBlocks.Add(mk(LastPrintPanel));
                printBlocksLevel.Add(mk(LastPrintPanelLevel.Count > 0 ? LastPrintPanelLevel : LastPrintPanel));
            }
            for (int s = 0; s < 4; s++) {
                var sec = LastSecs[s]; if (sec.Count == 0 || !has(dxfSel[i], s)) continue;
                var bb = Box(sec.SelectMany(e => e.Pts).ToList());
                allS[s].Add(Text("REF", (bb[2] - bb[0]) / 2, curS[s] - hh, hh, 0, LastTitle.ToUpperInvariant().Replace("%%D", "%%d")));
                allS[s].AddRange(MoveEnts(sec, -bb[0], curS[s] - hh - 4 - bb[3]));
                curS[s] -= hh + 4 + (bb[3] - bb[1]) + sp;
            }
            totalLen += LastLen;
            string pv = prevSel[i];
            if (Enumerable.Range(0, 4).Any(s => has(pv, s))) {
                anyPrev = true;
                toc.Append("<div class='card'><div class='ply'>" + Html(LastTitle) + "</div>" +
                           "<div class='sub'>" + LastCount + " splices &middot; roll " + LastLen.ToString("0.0", IC) + " in (" + (LastLen / 12).ToString("0.00", IC) + " ft)" +
                           (Staggered(LastPat) ? " &middot; staggered: " + StagDesc(LastPat) : "") + "</div>" +
                           (has(pv, 0) ? "<div class='lbl'>Panel</div>" + LastPanelSvg : "") +
                           (has(pv, 1) ? "<div class='lbl'>Roll nest</div>" + LastNestSvg : "") +
                           (has(pv, 2) ? "<div class='lbl'>Craft paper template nesting - sheet " + F(TemplateH) + " x " + LastSheetL.ToString("0.00", IC) + " in</div>" + LastTmplSvg : "") +
                           (has(pv, 3) ? "<div class='lbl'>Individual splices</div>" + LastSplSvg : "") + "</div>");
                body.Append("<details><summary>" + Html(LastTitle) + " - splice sizes</summary><pre>" + Html(lg) + "</pre></details>");
            }
        }
        if (OverlayOnly) {
            // quick check: rule check + every ply's splice lines, for the window to draw (no files)
            int nF = checks.Count(c => !c.Key);
            log.AppendLine("SPLICE RULE CHECK (" + mat + "): " + (nF == 0 ? "all rules met" : nF + " NOT met"));
            foreach (var c in checks) log.AppendLine("  " + (c.Key ? "OK   " : "FAIL ") + c.Value.Replace("&#176;", " deg"));
            log.AppendLine("PANEL " + F(L) + " " + F(W));
            for (int i = 0; i < plies.Length; i++) {
                log.AppendLine("PLY " + i + " " + plies[i] + " " + angs[i].ToString("0.##", IC));
                if (segsOf[i] != null) foreach (var sg in segsOf[i])
                    log.AppendLine("SEG " + i + " " + F(sg[0].X) + " " + F(sg[0].Y) + " " + F(sg[1].X) + " " + F(sg[1].Y));
            }
            return log.ToString();
        }
        // optional panel name goes in front of the usual file name
        string safeName = new string(panelName.Select(ch => Path.GetInvalidFileNameChars().Contains(ch) ? '_' : ch).ToArray()).Trim();
        string fb0 = Path.Combine(outDir, (safeName.Length > 0 ? safeName + "_" : "") + "Panel" + F(W) + "x" + F(L) + "_" + plies.Length + "Ply");
        // never overwrite: if the name is taken, add " (1)", " (2)", ... the way Windows does (the DXF and its preview
        // always get the same number)
        string fb = fb0;
        for (int dup = 1; File.Exists(fb + ".dxf") || File.Exists(fb + "_Preview.html"); dup++) fb = fb0 + " (" + dup + ")";

        // ---- all plies overlaid: the panel with every ply's splice lines, one colour (and DXF layer) per ply ----
        var ovl = new List<Ent>();
        {
            var rect = new List<Pt> { new Pt(0, 0), new Pt(L, 0), new Pt(L, W), new Pt(0, W) };
            ovl.Add(Poly("REF", rect));
            int[] aci = { 5, 30, 6, 4, 1, 3, 200, 40, 140, 220, 94, 174 };
            string[] hex = { "#0000ff", "#ff7f00", "#ff00ff", "#00a8a8", "#e00000", "#00a000", "#7f00ff", "#b08000", "#0070c0", "#c00060", "#4c8000", "#005c80" };
            double th3 = Math.Min(2.5, Math.Max(0.5, W / (2.4 * plies.Length + 2)));
            for (int i = 0; i < plies.Length; i++) {
                string lay = "OVL_PLY_" + new string(plies[i].Select(ch => char.IsLetterOrDigit(ch) ? char.ToUpperInvariant(ch) : '_').ToArray());
                LayerColor[lay] = aci[i % aci.Length]; HexColor[lay] = hex[i % hex.Length];
                if (segsOf[i] != null) foreach (var sg in segsOf[i]) ovl.Add(Line(lay, sg[0].X, sg[0].Y, sg[1].X, sg[1].Y));
                double y = W - th3 * (1 + 2.4 * i), x = L + 4;
                string txt = "Ply " + plies[i] + " (" + (angs[i] > 0 ? "+" : "") + angs[i].ToString("0.##", IC) + "%%d)" +
                             (segsOf[i] == null || segsOf[i].Count == 0 ? " - no splices" : "");
                ovl.Add(Line(lay, x, y + 0.4 * th3, x + 4 * th3, y + 0.4 * th3));
                ovl.Add(Text(lay, x + 4.8 * th3 + Visible(txt).Length * 0.3 * th3, y, th3, 0, txt));
            }
        }
        {   // put it at the top of the panel layout drawing
            var b = Box(ovl.SelectMany(e => e.Pts).ToList());
            var top = new List<Ent> { Text("REF", (b[2] - b[0]) / 2, 30 + (b[3] - b[1]) + 8, 3, 0, "ALL PLIES OVERLAID - splice lines of every ply, one colour per ply") };
            top.AddRange(MoveEnts(ovl, -b[0], 30 - b[1]));
            allS[0].InsertRange(0, top);
        }
        // the drawings that go into the one DXF file
        var written = new List<string>();
        var secs = allS;

        // ---- print page: every ply's panel and roll nest (side by side under the ply's heading), the ply blocks
        //      in a grid inside one 8.5 x 11 frame (portrait or landscape, whichever the drawing fills best) ----
        // all of it on the default layer 0, so it prints without layer colours; no page title, only the ply headings
        var printPage = PrintPageL0(printBlocks, "");
        if (printPage.Count > 0) {   // second page, to the right of the first: the panels with level text, no arrows
            var page2 = PrintPageL0(printBlocksLevel, "");
            var b1 = Box(printPage.SelectMany(e => e.Pts).ToList()); var b2 = Box(page2.SelectMany(e => e.Pts).ToList());
            printPage.AddRange(MoveEnts(page2, b1[2] + 0.1 * (b1[2] - b1[0]) - b2[0], b1[1] - b2[1]));
        }

        // ---- craft paper templates for the whole laminate ----
        if (plies.Length > 1 && DoTemplates) Progress(++stepNo, stepsTot, "Craft paper templates for all plies (sheets up to 215 in)");
        if (plies.Length > 1 && DoTemplates) {
            // (a) every splice of every ply on one sheet
            var pcs = new List<List<Pt>>(); var a1 = new List<string>(); var a2 = new List<string>(); var gA = new List<int>();
            for (int i = 0; i < plies.Length; i++)
                for (int k = 0; k < flatsOf[i].Count; k++) { pcs.Add(flatsOf[i][k]); a1.Add(l1Of[i]); a2.Add(namesOf[i][k]); gA.Add(i); }
            string infA;
            entsA = MultiTemplate(pcs, a1, a2, gA, "CRAFT PAPER TEMPLATE NESTING - ALL PLIES", textH, cutL, penL, out infA);
            log.AppendLine("Craft paper template nesting, all plies: " + infA);
            log.AppendLine();
        }
        // (b) one set of templates per absolute angle (plus and minus together; a -angle piece is the same template
        //     turned over) and per stagger: plies at that angle whose splices differ in size each get their own set
        //     ("Stagger 1", "Stagger 2", ...); plies with the same splices share one. No ply number on the labels.
        List<Ent> entsG = null;
        if (plies.Length > 1 && DoTemplates) Progress(++stepNo, stepsTot, "Craft paper templates, one set per angle and stagger");
        if (plies.Length > 1 && DoTemplates) {
            // splice layout signature: the sorted piece sizes (area and perimeter), the same for a mirrored (-angle) ply
            Func<int, string> sig = p => string.Join(";", flatsOf[p].Select(f => {
                double per = 0; for (int q = 0; q < f.Count; q++) { var u = f[q]; var v = f[(q + 1) % f.Count]; per += Math.Sqrt((u.X - v.X) * (u.X - v.X) + (u.Y - v.Y) * (u.Y - v.Y)); }
                return Math.Abs(Area(f)).ToString("0.0", IC) + "/" + per.ToString("0.0", IC); }).OrderBy(s => s, StringComparer.Ordinal).ToArray());
            var keys = new List<string>(); var absA = new List<double>(); var first = new List<int>(); var signs = new List<HashSet<int>>(); var members = new List<List<int>>();
            for (int i = 0; i < plies.Length; i++) {
                double a = Math.Round(Math.Abs(angs[i]), 4); string key = a.ToString("0.####", IC) + "|" + sig(i); int g = keys.IndexOf(key);
                if (g < 0) { keys.Add(key); absA.Add(a); first.Add(i); signs.Add(new HashSet<int>()); members.Add(new List<int>()); g = keys.Count - 1; }
                signs[g].Add(Math.Sign(angs[i])); members[g].Add(i);
            }
            var pcs = new List<List<Pt>>(); var a1 = new List<string>(); var a2 = new List<string>(); var gA = new List<int>();
            for (int g = 0; g < keys.Count; g++) {
                int i = first[g];
                int nAt = absA.Count(x => x == absA[g]), nth = Enumerable.Range(0, g + 1).Count(h => absA[h] == absA[g]);
                string at = absA[g] == 0 ? "0%%d" : (signs[g].Count > 1 ? "%%p" : (angs[i] > 0 ? "+" : "-")) + absA[g].ToString("0.##", IC) + "%%d";
                if (nAt > 1) at += " Stagger " + nth;
                for (int k = 0; k < flatsOf[i].Count; k++) { pcs.Add(flatsOf[i][k]); a1.Add("Angle " + at); a2.Add(namesOf[i][k]); gA.Add(g); }
                log.AppendLine("All angles set " + Visible(at) + ": for ply " + string.Join(", ", members[g].Select(p => plies[p]).ToArray()));
            }
            string infG;
            entsG = MultiTemplate(pcs, a1, a2, gA, "CRAFT PAPER TEMPLATE NESTING - ALL ANGLES", textH, cutL, penL, out infG);
            log.AppendLine("Craft paper template nesting, all angles: " + infG.Replace("each ply kept together", "each set kept together"));
            log.AppendLine();
        }

        // ---- the one DXF file: each kind of drawing under a big heading, top to bottom ----
        Progress(stepsTot, stepsTot, "Writing the files");
        {
            string nm0 = panelName.Length > 0 ? panelName.ToUpperInvariant() + " - " : "";
            var parts = new List<KeyValuePair<string, List<Ent>>> {
                new KeyValuePair<string, List<Ent>>("PANEL LAYOUT", secs[0]),
                new KeyValuePair<string, List<Ent>>("ROLL NEST", secs[1]),
                new KeyValuePair<string, List<Ent>>("PRINT PAGES (8.5 x 11) - PANEL AND ROLL NEST PER PLY", printPage),
                new KeyValuePair<string, List<Ent>>("CRAFT PAPER TEMPLATES - ONE SHEET PER PLY", secs[2]),
                new KeyValuePair<string, List<Ent>>("CRAFT PAPER TEMPLATES - ALL PLIES", entsA),
                new KeyValuePair<string, List<Ent>>("CRAFT PAPER TEMPLATES - ALL ANGLES", entsG),
                new KeyValuePair<string, List<Ent>>("INDIVIDUAL SPLICES", secs[3]) };
            var every = new List<Ent>(); double cy = 0;
            foreach (var kv in parts) {
                if (kv.Value == null || kv.Value.Count == 0) continue;
                var b = Box(kv.Value.SelectMany(e => e.Pts).ToList());
                every.Add(Text(kv.Key.StartsWith("PRINT PAGE") ? "0" : "REF", (b[2] - b[0]) / 2, cy - 5, 5, 0, nm0 + kv.Key));
                every.AddRange(MoveEnts(kv.Value, -b[0], cy - 5 - 6 - b[3]));
                cy -= 5 + 6 + (b[3] - b[1]) + 60;
            }
            WriteDxf(fb + ".dxf", every, cutL, penL); written.Add(Path.GetFileName(fb + ".dxf"));
        }

        string title = (panelName.Length > 0 ? panelName + " - " : "") + "Panel " + F(W) + " x " + F(L) + " in, roll " + F(roll) + " in, " + mat + " - " + plies.Length + " plies";
        int nFail = checks.Count(c => !c.Key);
        var chk = new StringBuilder();
        chk.Append("<div class='card' style='width:41.25%;min-width:446px;box-sizing:border-box;margin:24px auto 14px'>" +
                   "<div class='ply'>Splice rule check - " + mat + (fab ? ", " + F(ov) + " in overlap" : ", butt splices") + "</div>" +
                   "<div class='sub' style='color:" + (nFail == 0 ? "#080'>All rules met" : "#c00'>" + nFail + " rule" + (nFail == 1 ? "" : "s") + " NOT met") + "</div>");
        if (checks.Count == 0) chk.Append("<div style='font-size:13px'>No splices to check.</div>");
        foreach (var c in checks)
            chk.Append("<div style='font-size:13px;margin:3px 0;color:" + (c.Key ? "#080" : "#c00") + "'>" + (c.Key ? "&#10004; " : "&#10008; ") + c.Value + "</div>");
        chk.Append("</div>");
        log.AppendLine("SPLICE RULE CHECK (" + mat + "): " + (nFail == 0 ? "all rules met" : nFail + " NOT met"));
        foreach (var c in checks) log.AppendLine("  " + (c.Key ? "OK   " : "FAIL ") + c.Value.Replace("&#176;", " deg"));
        log.AppendLine();
        if (anyPrev) File.WriteAllText(fb + "_Preview.html",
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
            "<div class='grid'><div class='card'><div class='ply'>All plies overlaid</div>" +
            "<div class='sub'>Splice lines of every ply on one panel, one colour per ply</div>" + Svg(ovl, cutL) + "</div>" + toc + "</div>" +
            "<div style='width:41.25%;min-width:446px;margin:0 auto'><h2 style='margin-top:24px'>Details</h2>" + body + "</div>" +
            chk + "</body></html>", new UTF8Encoding(false));
        if (anyPrev) written.Add(Path.GetFileName(fb + "_Preview.html"));
        log.AppendLine("Files: " + (written.Count == 0 ? "none (nothing was ticked)" : string.Join(", ", written.ToArray())));
        return log.ToString();
    }
}
'@

if (-not ('PlySplicer' -as [type])) {
    # the C# part is compiled once and kept in the temp folder (named by a hash of the code), so later runs start faster
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $hash = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($src)) | ForEach-Object { $_.ToString('x2') })
    $dll = Join-Path ([System.IO.Path]::GetTempPath()) ("PlySplicer_" + $hash.Substring(0, 16) + ".dll")
    if (Test-Path $dll) { try { Add-Type -Path $dll } catch { } }
    if (-not ('PlySplicer' -as [type])) {
        try { Add-Type -TypeDefinition $src -Language CSharp -ReferencedAssemblies System.Core -OutputAssembly $dll -OutputType Library -ErrorAction Stop; Add-Type -Path $dll } catch { }
    }
    if (-not ('PlySplicer' -as [type])) { Add-Type -TypeDefinition $src -Language CSharp -ReferencedAssemblies System.Core }
}

if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'out' }
$OutDir = [System.IO.Path]::GetFullPath($OutDir)
if ($Plies) {
    # e.g. -Plies "1:0,2:60,3:-60"  or, choosing parts per ply, "1:0:PRTS:PR,2:60:T:-"
    #   3rd field = DXF parts for this ply, 4th = preview parts: P panel, R roll nest, T template nest, S splices, - none
    #   (without them the ply gets the -Outputs parts in the DXF files and only the panel in the preview)
    $def = (($Outputs -split '[,; ]+' | Where-Object { $_ } | ForEach-Object { $_.Substring(0, 1).ToUpper() }) -join '')
    $ids = @(); $angs = @(); $dsel = @(); $psel = @()
    foreach ($item in ($Plies -split ',')) {
        $kv = $item.Trim() -split ':'
        if ($kv.Count -ne 2 -and $kv.Count -ne 4) { throw "Bad -Plies entry '$item' (use ply:angle, e.g. 2:60, or ply:angle:DXF:preview, e.g. 2:60:PRTS:PR)" }
        $ids += $kv[0].Trim(); $angs += [double]::Parse($kv[1].Trim(), [Globalization.CultureInfo]::InvariantCulture)
        if ($kv.Count -eq 4) { $dsel += $kv[2].Trim(); $psel += $kv[3].Trim() } else { $dsel += $def; $psel += 'P' }
    }
    [PlySplicer]::OverlayOnly = [bool]$CheckOnly
    $lp = @($Label -split '[,; ]+' | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() })
    [PlySplicer]::LabelName = $lp -contains 'name'; [PlySplicer]::LabelPly = $lp -contains 'ply'
    [PlySplicer]::LabelAngle = $lp -contains 'angle'; [PlySplicer]::LabelSplice = $lp -contains 'splice'; [PlySplicer]::LabelArrow = $lp -contains 'arrow'
    [PlySplicer]::PanelLabelName = $Name.Trim()
    [PlySplicer]::ShowProgress = [bool]$ShowProgress
    $res = [PlySplicer]::RunMany($PanelLength, $PanelWidth, $RollWidth, [string[]]$ids, [double[]]$angs, $OutDir, $TextHeight, $NestGap, $CutLayer, $PenLayer, $Material, $Overlap, [string[]]$dsel, [string[]]$psel, $Name, $Stagger, (-not $FreeFirst), $MinStagger, $MinSpacing)
    Write-Output $res
    if ($res -match 'RESULT: RULES NOT MET') { exit 3 }   # the splice rules can't be met: nothing was made
    if ($CheckOnly) { exit 0 }
} else {
    if ($Ply -eq '' -or $null -eq $Angle) { throw 'Give -Angle and -Ply, or -Plies "1:0,2:60,..."' }
    $ov = 0.0; if ($Material -eq 'Fabric') { $ov = $Overlap }
    [PlySplicer]::Run($PanelLength, $PanelWidth, $RollWidth, $Angle, $Ply, $OutDir, $TextHeight, $NestGap, $CutLayer, $PenLayer, $true, $ov, -1.0)
}
Write-Output "Files written to $OutDir"

