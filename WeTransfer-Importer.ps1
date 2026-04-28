Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem

[System.Windows.Forms.Application]::EnableVisualStyles()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Show-Message {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [string]$Title = 'WeTransfer Importer',

        [System.Windows.Forms.MessageBoxIcon]$Icon = [System.Windows.Forms.MessageBoxIcon]::Information
    )

    [void][System.Windows.Forms.MessageBox]::Show(
        $Message,
        $Title,
        [System.Windows.Forms.MessageBoxButtons]::OK,
        $Icon
    )
}

function Select-ZipFile {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Select DICOM ZIP File'
    $dialog.Filter = 'ZIP files (*.zip)|*.zip'
    $dialog.CheckFileExists = $true
    $dialog.Multiselect = $false

    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        return $null
    }

    return $dialog.FileName
}

function Read-PatientId {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Enter Patient ID'
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.ClientSize = New-Object System.Drawing.Size(360, 150)
    $form.Topmost = $true

    $label = New-Object System.Windows.Forms.Label
    $label.AutoSize = $true
    $label.Location = New-Object System.Drawing.Point(16, 18)
    $label.Text = 'Enter the numeric patient ID for this import:'
    $form.Controls.Add($label)

    $textBox = New-Object System.Windows.Forms.TextBox
    $textBox.Location = New-Object System.Drawing.Point(19, 48)
    $textBox.Width = 320
    $form.Controls.Add($textBox)

    $errorLabel = New-Object System.Windows.Forms.Label
    $errorLabel.AutoSize = $true
    $errorLabel.ForeColor = [System.Drawing.Color]::Firebrick
    $errorLabel.Location = New-Object System.Drawing.Point(16, 78)
    $errorLabel.Text = ''
    $form.Controls.Add($errorLabel)

    $okButton = New-Object System.Windows.Forms.Button
    $okButton.Text = 'OK'
    $okButton.Location = New-Object System.Drawing.Point(183, 105)
    $okButton.Width = 75
    $okButton.DialogResult = [System.Windows.Forms.DialogResult]::None
    $form.Controls.Add($okButton)

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = 'Cancel'
    $cancelButton.Location = New-Object System.Drawing.Point(264, 105)
    $cancelButton.Width = 75
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($cancelButton)

    $form.AcceptButton = $okButton
    $form.CancelButton = $cancelButton

    $script:selectedPatientId = $null

    $okButton.Add_Click({
        $value = $textBox.Text.Trim()

        if ([string]::IsNullOrWhiteSpace($value)) {
            $errorLabel.Text = 'Patient ID is required.'
            return
        }

        if ($value -notmatch '^\d+$') {
            $errorLabel.Text = 'Patient ID must contain digits only.'
            return
        }

        $script:selectedPatientId = $value
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })

    $form.Add_Shown({
        $textBox.Focus()
    })

    $dialogResult = $form.ShowDialog()
    $form.Dispose()

    if ($dialogResult -ne [System.Windows.Forms.DialogResult]::OK) {
        return $null
    }

    return $script:selectedPatientId
}

function Select-DestinationRoot {
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Select the folder where CBCT volumes are stored.'
    $dialog.ShowNewFolderButton = $true

    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
            return $null
        }

        return $dialog.SelectedPath
    }
    finally {
        $dialog.Dispose()
    }
}

function New-TemporaryDirectory {
    $path = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("DicomZipImport_{0}" -f ([System.Guid]::NewGuid().ToString('N')))
    [System.IO.Directory]::CreateDirectory($path) | Out-Null
    return $path
}

function Resolve-MainFolder {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExtractRoot
    )

    $topLevelDirectories = @(Get-ChildItem -LiteralPath $ExtractRoot -Directory)
    $topLevelFiles = @(Get-ChildItem -LiteralPath $ExtractRoot -File)

    if ($topLevelDirectories.Count -eq 1 -and $topLevelFiles.Count -eq 0) {
        return $topLevelDirectories[0].FullName
    }

    return $ExtractRoot
}

function Get-SourceDicomFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$MainFolder
    )

    $volMarFolder = Get-ChildItem -LiteralPath $MainFolder -Directory -Recurse |
        Where-Object { $_.Name -ieq 'VOL_MAR' } |
        Sort-Object FullName |
        Select-Object -First 1

    if ($volMarFolder) {
        $sourceFolder = $volMarFolder.FullName
    }
    else {
        $sourceFolder = $MainFolder
    }

    $dcmFiles = @(Get-ChildItem -LiteralPath $sourceFolder -File |
        Where-Object { $_.Extension -ieq '.dcm' } |
        Sort-Object Name)

    return [PSCustomObject]@{
        SourceFolder = $sourceFolder
        Files = $dcmFiles
        UsedVolMar = [bool]$volMarFolder
    }
}

function Test-DicomFileNames {
    param(
        [Parameter(Mandatory = $true)]
        [System.IO.FileInfo[]]$Files
    )

    $slicePattern = '^3DSlice\d+\.dcm$'
    $exportPattern = '^export\d+\.dcm$'

    $allExport = $true
    $allSlice = $true
    $invalidNames = New-Object System.Collections.Generic.List[string]

    foreach ($file in $Files) {
        $name = $file.Name

        if ($name -notmatch $exportPattern) {
            $allExport = $false
        }

        if ($name -notmatch $slicePattern) {
            $allSlice = $false
        }

        if (($name -notmatch $slicePattern) -and ($name -notmatch $exportPattern)) {
            $invalidNames.Add($name)
        }
    }

    return [PSCustomObject]@{
        AllExport = $allExport
        AllSlice = $allSlice
        InvalidNames = $invalidNames.ToArray()
    }
}

function Test-DriveWritable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $probeFile = Join-Path -Path $Path -ChildPath ('.write-test-{0}.tmp' -f ([System.Guid]::NewGuid().ToString('N')))

    try {
        [System.IO.File]::WriteAllText($probeFile, 'probe')
        [System.IO.File]::Delete($probeFile)
        return $true
    }
    catch {
        return $false
    }
}

function Get-NextVolumeFolder {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PatientFolder
    )

    $existingVolumes = @(Get-ChildItem -LiteralPath $PatientFolder -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^VOL_(\d+)$' } |
        ForEach-Object { [int]$matches[1] })

    if (-not $existingVolumes) {
        $nextNumber = 1
    }
    else {
        $nextNumber = (($existingVolumes | Measure-Object -Maximum).Maximum + 1)
    }

    return Join-Path -Path $PatientFolder -ChildPath ('VOL_{0}' -f $nextNumber)
}

function Import-DicomZip {
    $zipFile = Select-ZipFile
    if (-not $zipFile) {
        return
    }

    $patientId = Read-PatientId
    if (-not $patientId) {
        return
    }

    $destinationRoot = Select-DestinationRoot
    if (-not $destinationRoot) {
        return
    }

    $tempDirectory = $null

    try {
        if (-not (Test-Path -LiteralPath $destinationRoot -PathType Container)) {
            throw "The selected CBCT storage folder '$destinationRoot' is not available. Please choose an available folder and try again."
        }

        if (-not (Test-DriveWritable -Path $destinationRoot)) {
            throw "The selected CBCT storage folder '$destinationRoot' is not writable. Please confirm you have access and try again."
        }

        $tempDirectory = New-TemporaryDirectory
        $extractRoot = Join-Path -Path $tempDirectory -ChildPath 'Extracted'
        [System.IO.Directory]::CreateDirectory($extractRoot) | Out-Null

        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipFile, $extractRoot)

        $mainFolder = Resolve-MainFolder -ExtractRoot $extractRoot
        $sourceInfo = Get-SourceDicomFiles -MainFolder $mainFolder

        if (-not $sourceInfo.Files -or $sourceInfo.Files.Count -eq 0) {
            throw 'No DICOM (.dcm) files were found in the ZIP file in either the preferred VOL_MAR folder or the main extracted folder.'
        }

        $validation = Test-DicomFileNames -Files $sourceInfo.Files

        if ($validation.AllExport) {
            Show-Message -Title 'Import Blocked' -Icon Warning -Message 'The DICOM files are named export#.dcm and cannot be imported as-is.'
            return
        }

        if (-not $validation.AllSlice) {
            $details = ''
            if (@($validation.InvalidNames).Count -gt 0) {
                $details = "`r`nInvalid file names: {0}" -f (($validation.InvalidNames | Select-Object -First 10) -join ', ')
            }

            throw "The ZIP contains .dcm files that do not match the required 3DSlice#.dcm format.$details"
        }

        $patientFolder = Join-Path -Path $destinationRoot -ChildPath $patientId
        if (-not (Test-Path -LiteralPath $patientFolder -PathType Container)) {
            [System.IO.Directory]::CreateDirectory($patientFolder) | Out-Null
        }

        $volumeFolder = Get-NextVolumeFolder -PatientFolder $patientFolder
        [System.IO.Directory]::CreateDirectory($volumeFolder) | Out-Null

        $existingDestinationFiles = @(Get-ChildItem -LiteralPath $volumeFolder -Force -ErrorAction SilentlyContinue)
        if ($existingDestinationFiles.Count -gt 0) {
            throw "The destination folder '$volumeFolder' is not empty. Import was cancelled to avoid overwriting files."
        }

        foreach ($file in $sourceInfo.Files) {
            $destinationFile = Join-Path -Path $volumeFolder -ChildPath $file.Name
            [System.IO.File]::Copy($file.FullName, $destinationFile, $false)
        }

        Show-Message -Title 'Import Complete' -Icon Information -Message ("Imported {0} DICOM files to:`r`n{1}" -f $sourceInfo.Files.Count, $volumeFolder)
    }
    catch {
        Show-Message -Title 'Import Failed' -Icon Error -Message $_.Exception.Message
    }
    finally {
        if ($tempDirectory -and (Test-Path -LiteralPath $tempDirectory -PathType Container)) {
            Remove-Item -LiteralPath $tempDirectory -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Import-DicomZip
