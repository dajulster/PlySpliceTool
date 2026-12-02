# PlySpliceTool

A Windows tool that generates ply splice cut files for a rectangular composite panel.

- **Tape** (butt splices) or **Fabric** (overlap splices, 0.5–1.0 in overlap), edge-to-edge.
- Plies entered in stacking order; the tool staggers same-direction plies (within 15°)
  and checks the splice rules: minimum stagger between plies, minimum spacing for plies with
  fewer than 6 plies between them, and (fabric) 24 in spacing within a ply.
  If a rule can't be met, no files are made and the log says why.
- **Check layout** shows all plies overlaid on the panel with a pass/fail line.
- Outputs: one DXF per run (panel layout with all plies overlaid plus each ply, and optionally
  the roll nest, 8.5 x 11 print pages, craft paper template nesting and individual splices)
  and an HTML preview. Existing files are never overwritten.
- Choose what each splice label shows: panel name, ply, angle, splice number and fiber arrow.

Always check the result against your own specification before cutting.

Nothing to install. It uses only Windows PowerShell and .NET, which come with Windows 10/11.

## Use it

1. Download this repository (green **Code** button, then **Download ZIP**) and unzip it.
2. Double-click **Ply Splice Generator.bat**.
3. Choose Tape or Fabric, enter the panel size, roll width and plies, then click **Check layout** or **Generate files**.

See [README.txt](README.txt) for full instructions and command-line use.

## Files

| File | What it is |
| --- | --- |
| `Ply Splice Generator.bat` | Double-click launcher |
| `PlySpliceGUI.ps1` | The input window |
| `ply-splice.ps1` | The engine that writes the DXF and preview |
| `README.txt` | User instructions |
| `Output/` | Default folder for generated files |
