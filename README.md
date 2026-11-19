# PlySpliceTool

A Windows tool that generates ply splice cut files for a rectangular composite panel.
It creates one combined DXF and one HTML preview covering every ply you enter:
the spliced panel, a one-piece copy of the panel and the roll nest for each ply.

Nothing to install. It uses only Windows PowerShell and .NET, which come with Windows 10/11.

## Use it

1. Download this repository (green **Code** button, then **Download ZIP**) and unzip it.
2. Double-click **Ply Splice Generator.bat**.
3. Enter the panel height and width, the roll width and the plies, then click **Generate**.

See [README.txt](README.txt) for full instructions and command-line use.

## Files

| File | What it is |
| --- | --- |
| `Ply Splice Generator.bat` | Double-click launcher |
| `PlySpliceGUI.ps1` | The input window |
| `ply-splice.ps1` | The engine that writes the DXF and preview |
| `README.txt` | User instructions |
| `Output/` | Default folder for generated files |
