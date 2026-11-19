PLY SPLICE GENERATOR
====================

Nothing to install. Uses only Windows PowerShell and .NET, which come with Windows 10/11.

HOW TO USE
1. Copy this whole folder anywhere (desktop, network drive, USB stick). Keep the 3 files together.
2. Double-click "Ply Splice Generator.bat".
3. Enter panel height (vertical) and width (horizontal) in inches, roll width, and the
   plies - one per line as "ply, angle", e.g.
       1, 0
       2, 60
       3, -60
   Angle is in degrees from 0 deg vertical, counterclockwise positive.
   Height and width are used exactly as typed.
4. Click Generate. Files are saved in the "Output" folder inside this folder
   (use Browse... to pick a different one). The previews open in your web browser.
   All plies go into one DXF and one preview.

FILES (one pair per run, covering all the plies you entered)
  Panel<H>x<W>_Roll<R>_AllPlies.dxf   one drawing, plies stacked top to bottom; for each ply:
                                      the spliced panel and the roll nest (what you cut)
  Panel<H>x<W>_Roll<R>_Preview.html   one-page overview of every ply (panel + roll nest),
                                      total roll length, and splice sizes under "Details"
  A new run with the same panel and roll size overwrites these two files.
DXF is R12, inches. Layers: CUT (outlines, red), PEN (labels, arrows, bright green), REF (reference only, grey).

COMMAND LINE (optional)
  powershell -NoProfile -ExecutionPolicy Bypass -File ply-splice.ps1 -PanelWidth 44 -PanelLength 58.5 -RollWidth 20 -Plies "1:0,2:60,3:-60" -OutDir C:\PlySplices
  (on the command line -PanelWidth is the vertical edge = "height" in the window,
   and -PanelLength is the horizontal edge = "width" in the window)
  Optional: -TextHeight 1  -CutLayer CUT  -PenLayer PEN

IF IT WON'T RUN
Some company PCs lock down PowerShell scripts (Group Policy / AppLocker / "Constrained
Language Mode"). If the window never appears or you get an error about Add-Type or
scripts being disabled, ask IT to allow this folder's scripts.
