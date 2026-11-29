<#
.SYNOPSIS
    Build the bare-metal Rust firmware or bootloader and generate Verilog .mem images.
.PARAMETER Target
    "app" (default) or "bootloader"
.PARAMETER DebugBuild
    Build in debug profile instead of release
#>
param(
    [ValidateSet("app", "bootloader")]
    [string]$Target = "app",
    [switch]$DebugBuild
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot

# Prefer direct toolchain bin over ~/.cargo/bin shims (avoids rustup proxy issues)
$ToolchainBin = Join-Path $env:USERPROFILE ".rustup\toolchains\stable-x86_64-pc-windows-msvc\bin"
if ((Test-Path $ToolchainBin) -and ($env:PATH -notlike "*$ToolchainBin*")) {
    $env:PATH = "$ToolchainBin;$env:PATH"
}
$CargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
if ((Test-Path $CargoBin) -and ($env:PATH -notlike "*$CargoBin*")) {
    $env:PATH = "$env:PATH;$CargoBin"
}

function Find-Objcopy {
    foreach ($name in @("rust-objcopy", "cargo-objcopy", "riscv64-unknown-elf-objcopy", "llvm-objcopy")) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    $rustupRoot = Join-Path $env:USERPROFILE ".rustup\toolchains"
    if (Test-Path $rustupRoot) {
        $found = Get-ChildItem -Path $rustupRoot -Recurse -Filter "rust-objcopy.exe" -ErrorAction SilentlyContinue |
                 Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

if ($Target -eq "app") {
    $CrateDir = Join-Path $RootDir "firmware\rust-app"
    $ElfName  = "rv32i-mcu-app"
    $OutMem   = Join-Path $RootDir "firmware\prebuilt\rust_app.mem"
    $Depth    = 16384
} else {
    $CrateDir = Join-Path $RootDir "firmware\bootloader"
    $ElfName  = "rv32i-bootloader"
    $OutMem   = Join-Path $RootDir "firmware\prebuilt\bootloader.mem"
    $Depth    = 1024
}

$Profile = if ($DebugBuild) { "debug" } else { "release" }

Push-Location $CrateDir
try {
    Write-Host "=== Building $ElfName ($Profile) ===" -ForegroundColor Cyan
    if ($DebugBuild) {
        cargo build
    } else {
        cargo build --release
    }
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed for $ElfName" }

    $ElfPath = Join-Path $CrateDir "target\riscv32i-unknown-none-elf\$Profile\$ElfName"
    $BinPath = "$ElfPath.bin"

    $Objcopy = Find-Objcopy
    if (-not $Objcopy) {
        throw "No objcopy found! Ensure rustup rust-objcopy or cargo-binutils is installed."
    }

    if ($Objcopy -like "*cargo-objcopy*") {
        if ($DebugBuild) {
            cargo objcopy -- -O binary $BinPath
        } else {
            cargo objcopy --release -- -O binary $BinPath
        }
    } else {
        & $Objcopy -O binary $ElfPath $BinPath
    }
    if ($LASTEXITCODE -ne 0) { throw "objcopy failed for $ElfPath" }

    $BinSize = (Get-Item $BinPath).Length
    Write-Host "=== Converting $BinPath ($BinSize bytes) -> $OutMem ===" -ForegroundColor Cyan
    python (Join-Path $RootDir "tools\bin2mem.py") $BinPath $OutMem --depth $Depth
    if ($LASTEXITCODE -ne 0) { throw "bin2mem.py failed" }

    Write-Host "Done! Binary: $BinPath ($BinSize bytes) | Mem: $OutMem" -ForegroundColor Green
} finally {
    Pop-Location
}
