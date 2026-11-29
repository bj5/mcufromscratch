<#
.SYNOPSIS
    Run Verilog-2001 testbenches using Icarus Verilog (iverilog/vvp) or Vivado xsim.
.PARAMETER Simulator
    "auto" (default), "iverilog", or "xsim"
.PARAMETER Test
    "all" (default), "alu", "uart", "timer_gpio", "i2c", "soc", or "rust"
#>
param(
    [ValidateSet("auto", "iverilog", "xsim")]
    [string]$Simulator = "auto",
    [ValidateSet("all", "alu", "uart", "timer_gpio", "i2c", "soc", "rust")]
    [string]$Test = "all"
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$SimBuild = Join-Path $RootDir "sim\build"
New-Item -ItemType Directory -Force -Path $SimBuild | Out-Null

function Find-VivadoBin {
    $cmd = Get-Command xvlog -ErrorAction SilentlyContinue
    if ($cmd) { return (Split-Path -Parent $cmd.Source) }

    if ($env:XILINX_VIVADO) {
        $cand = Join-Path $env:XILINX_VIVADO "bin"
        if (Test-Path (Join-Path $cand "xvlog.bat")) { return $cand }
    }

    $searchRoots = @("C:\AMDDesignTools", "C:\Xilinx\Vivado")
    foreach ($root in $searchRoots) {
        if (Test-Path $root) {
            $found = Get-ChildItem -Path $root -Recurse -Depth 3 -Filter "xvlog.bat" -ErrorAction SilentlyContinue |
                     Sort-Object FullName -Descending | Select-Object -First 1
            if ($found) { return $found.DirectoryName }
        }
    }
    return $null
}

if ($Simulator -eq "auto") {
    if (Get-Command iverilog -ErrorAction SilentlyContinue) {
        $Simulator = "iverilog"
    } else {
        $vivBin = Find-VivadoBin
        if ($vivBin) {
            $Simulator = "xsim"
            if ($env:PATH -notlike "*$vivBin*") {
                $env:PATH = "$vivBin;$env:PATH"
            }
        } else {
            Write-Error "No Verilog simulator found (checked iverilog and Vivado xvlog)."
        }
    }
} elseif ($Simulator -eq "xsim") {
    $vivBin = Find-VivadoBin
    if (-not $vivBin) {
        Write-Error "Vivado xsim (xvlog.bat) not found."
    }
    if ($env:PATH -notlike "*$vivBin*") {
        $env:PATH = "$vivBin;$env:PATH"
    }
}

$CoreSrc = @(
    "rtl/core/rv32i_alu.v",
    "rtl/core/rv32i_regfile.v",
    "rtl/core/rv32i_decoder.v",
    "rtl/core/rv32i_csr.v",
    "rtl/core/rv32i_hazard.v",
    "rtl/core/rv32i_core.v"
)
$BusMemSrc = @(
    "rtl/bus/axi4lite_interconnect.v",
    "rtl/mem/axi4lite_bram.v",
    "rtl/mem/axi4lite_bootrom.v"
)
$PeriphSrc = @(
    "rtl/periph/axi4lite_uart.v",
    "rtl/periph/axi4lite_gpio.v",
    "rtl/periph/axi4lite_timer.v",
    "rtl/periph/axi4lite_i2c.v"
)

$Suites = [ordered]@{
    "alu"        = @{ Top = "tb_rv32i_alu";          Files = @("rtl/core/rv32i_alu.v", "sim/tb/tb_rv32i_alu.v") }
    "uart"       = @{ Top = "tb_axi4lite_uart";      Files = @("rtl/periph/axi4lite_uart.v", "sim/tb/tb_axi4lite_uart.v") }
    "timer_gpio" = @{ Top = "tb_axi4lite_timer_gpio"; Files = @("rtl/periph/axi4lite_timer.v", "rtl/periph/axi4lite_gpio.v", "sim/tb/tb_axi4lite_timer_gpio.v") }
    "i2c"        = @{ Top = "tb_axi4lite_i2c";       Files = @("rtl/periph/axi4lite_i2c.v", "sim/models/i2c_slave_model.v", "sim/tb/tb_axi4lite_i2c.v") }
    "soc"        = @{ Top = "tb_rv32i_soc";          Files = $CoreSrc + $BusMemSrc + $PeriphSrc + @("rtl/soc/rv32i_soc.v", "sim/models/i2c_slave_model.v", "sim/tb/tb_rv32i_soc.v") }
}

if (Test-Path (Join-Path $RootDir "sim\tb\tb_rv32i_rust_app.v")) {
    $Suites["rust"] = @{ Top = "tb_rv32i_rust_app"; Files = $CoreSrc + $BusMemSrc + $PeriphSrc + @("rtl/soc/rv32i_soc.v", "sim/tb/tb_rv32i_rust_app.v") }
}

if ($Test -eq "all") {
    $ToRun = @("alu", "uart", "timer_gpio", "i2c", "soc")
} elseif ($Suites.Contains($Test)) {
    $ToRun = @($Test)
} else {
    throw "Test '$Test' is not available yet."
}

Push-Location $RootDir
try {
    foreach ($Name in $ToRun) {
        $Cfg = $Suites[$Name]
        $Top = $Cfg.Top
        $Files = $Cfg.Files
        Write-Host "`n=== Running Testbench: $Top ($Simulator) ===" -ForegroundColor Cyan

        if ($Simulator -eq "iverilog") {
            $OutVvp = Join-Path $SimBuild "$Top.vvp"
            & iverilog -g2001 -Wall -I rtl/core -o $OutVvp $Files
            if ($LASTEXITCODE -ne 0) { throw "iverilog compilation failed for $Top" }
            $Out = & vvp $OutVvp | Out-String
        } else {
            $XvlogLog = Join-Path $SimBuild "${Top}_xvlog.log"
            $XelabLog = Join-Path $SimBuild "${Top}_xelab.log"
            $XsimLog  = Join-Path $SimBuild "${Top}_xsim.log"
            $Snapshot = "${Top}_sim"

            & xvlog.bat -i rtl/core -log $XvlogLog $Files
            if ($LASTEXITCODE -ne 0) {
                Get-Content $XvlogLog -ErrorAction SilentlyContinue | Write-Host
                throw "xvlog failed for $Top"
            }

            & xelab.bat "work.$Top" -s $Snapshot -log $XelabLog
            if ($LASTEXITCODE -ne 0) {
                Get-Content $XelabLog -ErrorAction SilentlyContinue | Write-Host
                throw "xelab failed for $Top"
            }

            $Out = (& xsim.bat $Snapshot -runall -log $XsimLog | Out-String)
            if ($LASTEXITCODE -ne 0) {
                Write-Host $Out
                throw "xsim failed for $Top"
            }
        }

        Write-Host $Out
        if (($Out -match "ERROR:") -or ($Out -match "FAIL") -or ($Out -notmatch "ALL TESTS PASSED")) {
            throw "Testbench $Top failed!"
        }
    }
    Write-Host "`nALL REQUESTED TESTBENCHES PASSED!" -ForegroundColor Green
} finally {
    # Clean temporary xsim artifacts from repo root
    foreach ($tmp in @("xsim.dir", "xvlog.pb", "xelab.pb", "xsim.jou", "xvlog.jou", "xelab.jou")) {
        $p = Join-Path $RootDir $tmp
        if (Test-Path $p) { Remove-Item -Recurse -Force $p -ErrorAction SilentlyContinue }
    }
    Pop-Location
}
