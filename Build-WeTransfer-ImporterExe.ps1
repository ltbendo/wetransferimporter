Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$outputDirectory = Join-Path -Path $projectRoot -ChildPath 'dist'
$buildDirectory = Join-Path -Path $projectRoot -ChildPath 'build\wrapper'
$sourceScriptPath = Join-Path -Path $projectRoot -ChildPath 'WeTransfer-Importer.ps1'
$wrapperSourcePath = Join-Path -Path $buildDirectory -ChildPath 'WeTransfer-Importer.cs'
$targetExe = Join-Path -Path $outputDirectory -ChildPath 'WeTransfer-Importer.exe'

if (-not (Test-Path -LiteralPath $sourceScriptPath -PathType Leaf)) {
    throw "Source script not found: $sourceScriptPath"
}

[System.IO.Directory]::CreateDirectory($outputDirectory) | Out-Null
[System.IO.Directory]::CreateDirectory($buildDirectory) | Out-Null

$scriptContent = Get-Content -LiteralPath $sourceScriptPath -Raw
$scriptBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($scriptContent))

$wrapperSource = @"
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows.Forms;

internal static class Program
{
    [STAThread]
    private static int Main()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "WeTransferImporter_" + Guid.NewGuid().ToString("N"));
        string scriptPath = Path.Combine(tempRoot, "WeTransfer-Importer.ps1");

        try
        {
            Directory.CreateDirectory(tempRoot);
            byte[] scriptBytes = Convert.FromBase64String("$scriptBase64");
            File.WriteAllText(scriptPath, Encoding.UTF8.GetString(scriptBytes), new UTF8Encoding(true));

            ProcessStartInfo startInfo = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = "-ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + scriptPath + "\"",
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory
            };

            using (Process process = Process.Start(startInfo))
            {
                if (process == null)
                {
                    MessageBox.Show(
                        "The importer could not be started.",
                        "WeTransfer Importer",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error);
                    return 1;
                }

                process.WaitForExit();
                return process.ExitCode;
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                ex.Message,
                "WeTransfer Importer",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }
        finally
        {
            try
            {
                if (Directory.Exists(tempRoot))
                {
                    Directory.Delete(tempRoot, true);
                }
            }
            catch
            {
            }
        }
    }
}
"@

[System.IO.File]::WriteAllText($wrapperSourcePath, $wrapperSource, [System.Text.Encoding]::UTF8)

$compilerCandidates = @(
    'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe',
    'C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe'
)

$compilerPath = $compilerCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $compilerPath) {
    throw 'The C# compiler (csc.exe) was not found.'
}

& $compilerPath `
    /nologo `
    /target:winexe `
    /optimize+ `
    /out:$targetExe `
    /reference:System.dll `
    /reference:System.Windows.Forms.dll `
    /reference:System.Drawing.dll `
    $wrapperSourcePath

if ($LASTEXITCODE -ne 0) {
    throw "Compilation failed with exit code $LASTEXITCODE."
}

if (-not (Test-Path -LiteralPath $targetExe -PathType Leaf)) {
    throw 'Compilation completed without producing the expected executable.'
}

Write-Host "Built executable: $targetExe"
