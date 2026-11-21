PLY SPLICE GENERATOR
====================

Nothing to install. Uses only Windows PowerShell and .NET, which come with Windows 10/11.

HOW TO USE
1. Copy this whole folder anywhere (desktop, network drive, USB stick). Keep the files together.
2. Double-click "Ply Splice Generator.bat".
3. Choose the material (Tape is selected to start):
     Tape   - strips are butt spliced edge-to-edge (no overlap)
     Fabric - strips overlap; enter the overlap, 0.5 to 1.0 in (default 0.5)
4. Optionally enter a panel name; it goes in front of every file name, e.g.
   "SAT-01 skin_Panel44x58.5_Roll20_Tape_RollNest.dxf". Then enter panel height (vertical)
   and width (horizontal) in inches (44 x 68 to start), the roll width and the largest label
   text height. Height and width are used exactly as typed.
5. Fill in the ply table, one row per ply in stacking order (top row = first ply):
     Ply    - numbered automatically 1, 2, 3 ... in stacking order
     Angle  - degrees from 0 deg vertical, counterclockwise positive (e.g. 45 or -45)
   Add ply / Remove / Move up / Move down change the rows; the ply numbers follow.
   Choose the staggering (see below): Best pieces or Evenly spaced, and whether each direction's
   first ply starts centred (ticked to start; untick to let it move too, for bigger pieces).
   In the "Splice rules" box the two rule values can be changed (see SPLICE STAGGER AND RULE
   CHECK): Min stagger - default 3 in for Tape, 6 in for Fabric; Min spacing - default 1.5 in.
   In the "DXF files to make" box, untick any of Roll nesting / Individual splices / Craft
   paper templates you don't need (all ticked to start; with Craft paper templates unticked no
   template nesting is done at all, which is the slowest part).
6. Optional: click "Check layout" first. In a second or two the bottom of the window shows all
   the plies overlaid on the panel (one colour per ply) with a green / red line saying whether
   every splice rule is met; the details are in the Log tab. No files are made.
7. Click "Generate files". It refreshes the layout picture first, then makes the panel layout DXF,
   the everything-in-one DXF, the ticked DXF files below, and an HTML preview of each ply's
   panel. Files are saved in the "Output" folder inside this folder (use Browse... to pick a
   different one). The preview opens in your web browser. A run takes a few seconds; the bar at
   the very bottom of the window shows each step while it works, and the window stays usable.
   Closing the window while it is working asks first, then stops the run.

SPLICE STAGGER AND RULE CHECK (built in)
  The plies entered are treated as one laminate, in the order entered. Splices "run the same
  direction" when their ply angles are within 15 deg of each other (0 and 180 count as the same).
  Only edge-to-edge splices are made (strips side by side, each running the full panel length).
  Each ply starts centred (symmetric about the panel centre line). Two ways to stagger:
    - BEST PIECES (default): a later ply that needs staggering has its whole strip pattern
      shifted across the fibres (every strip stays the full roll width). It avoids splices too wide for the template paper, uses the fewest
      splices, then balances two goals: the narrowest piece as wide as possible, and the splices
      as close as possible to midway between the splices of the nearby same-direction plies.
    - EVENLY SPACED: all plies at the same angle (0 and 180 count as the same) share the strip
      pitch out in equal steps - e.g. four 0 deg plies on a 20 in tape roll are 5 in apart - so
      when they are overlaid the splices are evenly spaced. Each next ply takes the free step
      furthest from the ply before it. Only sets that need staggering are spread out.
  "Start each direction's first ply centred" (ticked to start): the first ply of each direction
  keeps the centred layout. Untick it and the first ply may move too: Best pieces tries
  positions for it and places the rest of its direction after it; Evenly spaced slides the
  whole set together (keeping the equal steps). Either way the tool keeps what is best for all
  those plies: rules met, no splice too wide for the template paper, fewest splices, then the
  narrowest piece as wide as possible.
  The rules:
    - the nearest earlier same-direction ply has its splices at least the min stagger away
      (default 3 in Tape, 6 in Fabric)
    - any same-direction ply with fewer than 6 plies between has no splice within the min
      spacing (default 1.5 in)
    - (Fabric) splices within one ply are at least 24 in apart - this depends only on the roll:
      roll width minus overlap must be at least 24 in. The tool can't fix this; it reports it.
  RULES ARE ALWAYS MET: before anything is made, the tool checks every rule. If the chosen
  settings miss one, it tries again the other ways (first ply free to move, then Best pieces)
  and says in the log which it used. If no way meets every rule (e.g. a Fabric roll narrower
  than 24.5 in), NO FILES ARE MADE: a message lists the rules that fail and what to change.
  "Check layout" shows the same, in red. The pass/fail list is also at the bottom of the
  preview and the end of the log.
  Check the result against your own specification before cutting.

FILES (the per-ply files hold every ply, stacked top to bottom; with a panel name, every file
       name starts with "<name>_")
  Panel<H>x<W>_Roll<R>_<Material>_PanelLayout.dxf    at the top, ALL PLIES OVERLAID: the panel with every
                                                     ply's splice lines, each ply in its own colour and on
                                                     its own layer (OVL_PLY_<n>), with a legend; then for
                                                     each ply the spliced panel and a one-piece copy
  Panel<H>x<W>_Roll<R>_<Material>_RollNest.dxf       the splices nested on the roll
  Panel<H>x<W>_Roll<R>_<Material>_TemplateNest.dxf   craft paper template nesting, one sheet per ply
  Panel<H>x<W>_Roll<R>_<Material>_TemplateNest_AllPlies.dxf
                                                     craft paper templates for every ply, on as few
                                                     48 x 215 in sheets as possible
  Panel<H>x<W>_Roll<R>_<Material>_Splices.dxf        each splice on its own: as in the panel, and
                                                     with the fibres horizontal
  Panel<H>x<W>_Roll<R>_<Material>_Everything.dxf     all of the above DXF drawings in one file, each
                                                     kind under a large heading
  Panel<H>x<W>_Roll<R>_<Material>_Preview.html       all plies overlaid, each ply's panel, total roll
                                                     length, splice sizes under "Details", and the
                                                     splice rule check at the bottom
  (The all-plies template file is made when there is more than one ply.)
  A new run with the same panel, roll and material overwrites these files.

CRAFT PAPER TEMPLATES
  Every template sheet is 48 in tall (grey REF outline). Pieces are 1 in apart and at least
  2.5 in from the sheet edges, each turned to any angle (never mirrored) to use as little paper
  as possible; the fibre arrow on each piece turns with it. The nesting is a good search, not
  a guaranteed best.
  ONE SHEET PER PLY (_TemplateNest.dxf): each sheet as long as that ply needs.
  ALL PLIES (_TemplateNest_AllPlies.dxf): sheets are at most 215 in long; the pieces go on as
  few sheets as possible, labelled "SHEET 1 OF 3" and so on. Each ply is kept together on one
  sheet when that needs no extra sheets.
  When staggering, the tool also avoids layouts with a splice too wide for the 48 in sheet
  (wider than 43 in whichever way it is turned).
DXF is R12, inches. Layers: CUT (outlines, red), PEN (labels, arrows, bright green), REF (reference only, grey),
and OVL_PLY_<n> (overlay lines, reference only).
With Fabric, neighbouring splices overlap on the panel drawing, so each overlap shows as two lines.

COMMAND LINE (optional)
  powershell -NoProfile -ExecutionPolicy Bypass -File ply-splice.ps1 -PanelWidth 44 -PanelLength 58.5 -RollWidth 20 -Plies "1:0,2:60,3:-60" -Material Tape -OutDir C:\PlySplices
  (on the command line -PanelWidth is the vertical edge = "height" in the window,
   and -PanelLength is the horizontal edge = "width" in the window)
  Optional: -Name "SAT-01 skin"  -Stagger Best|Even  -FreeFirst  -MinStagger 3  -MinSpacing 1.5  -Outputs "Panel,Roll,Template,Splices"  -CheckOnly (layout + rule check only, no files)  -Material Fabric -Overlap 0.5  -TextHeight 1  -CutLayer CUT  -PenLayer PEN

IF IT WON'T RUN
Some company PCs lock down PowerShell scripts (Group Policy / AppLocker / "Constrained
Language Mode"). If the window never appears or you get an error about Add-Type or
scripts being disabled, ask IT to allow this folder's scripts.
