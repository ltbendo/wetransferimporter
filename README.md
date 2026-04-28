# WeTransfer Importer

This workspace contains a Windows PowerShell GUI script for importing approved DICOM ZIP contents into a selected CBCT volume storage folder.

## Run

Open PowerShell on the target workstation and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\WeTransfer-Importer.ps1
```

For a double-click launch, you can also use:

- `WeTransfer-Importer.cmd` to start the importer from File Explorer.
- `WeTransfer-Importer.vbs` to start the importer without showing a PowerShell console window.
- `dist\WeTransfer-Importer.exe` after running the build script below.

Either file can be copied to the desktop as a shortcut target.

## Build EXE

To package the importer as a standalone `.exe`, run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Build-WeTransfer-ImporterExe.ps1
```

The build script compiles a small Windows launcher that embeds the PowerShell importer and writes the packaged executable to `dist\WeTransfer-Importer.exe`.

## Behavior

- Prompts the user to choose a `.zip` file.
- Prompts for a numeric patient ID.
- Prompts the user to choose the folder where CBCT volumes are stored.
- Extracts the ZIP into a temporary folder and prefers a `VOL_MAR` folder when present.
- Imports only files named `3DSlice<number>.dcm`.
- Blocks imports when the files are named `export<number>.dcm`.
- Creates or reuses `<CBCT storage folder>\<PatientID>` and writes into the next available `VOL_n` folder.
- Keeps the original ZIP and removes temporary extracted files after completion.

## Notes

- The selected CBCT storage folder must be available and writable.
- The script copies files into the destination; it does not modify the source ZIP.
