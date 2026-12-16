# =============================================================================
# build.ps1 -- Tetris ROM build: RARS assemble game.s -> verify base-0 -> tetris.mem
#   Usage: run from stage3 dir:  .\build.ps1
#   Output: riscv-cpu.srcs/sources_1/new/mem/tetris.mem (2048 lines, zero padded)
# =============================================================================
$ErrorActionPreference = 'Stop'

$rars = 'E:\experiments_and_reports\hardware_training\RISC-V汇编工具与测试用例5.0\rars1_6.jar'
$root = 'E:\experiments_and_reports\hardware_training\verilog\software\tetris'
$tmp  = 'E:\experiments_and_reports\hardware_training\Tetris_Project_Planning\tmpdocs'
$mem  = 'E:\experiments_and_reports\hardware_training\verilog\riscv-cpu\riscv-cpu.srcs\sources_1\new\mem\tetris.mem'

New-Item -ItemType Directory -Force $tmp | Out-Null
Write-Host '=== RARS assemble ==='
java -jar $rars a dump .text HexText "$tmp\tetris.hex" "$root\stage1\game.s"
if ($LASTEXITCODE -ne 0) { throw 'RARS assemble failed' }

$words = Get-Content "$tmp\tetris.hex" | Where-Object { $_.Trim() -ne '' } | ForEach-Object { $_.Trim() }
Write-Host "instruction words: $($words.Count)"
if ($words[0] -ne '00008137') {
    throw "base check failed: first word should be lui sp,0x8 = 00008137, got $($words[0]) (text base is not 0)"
}
Write-Host 'base check passed (text starts at 0)'
if ($words.Count -gt 2048) {
    throw "program too large: $($words.Count) words > 2048"
}

$lines = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt 2048; $i++) {
    if ($i -lt $words.Count) { $lines.Add($words[$i]) } else { $lines.Add('00000000') }
}
[System.IO.File]::WriteAllLines($mem, $lines)
Write-Host "generated: $mem ($($words.Count) instructions + zero padding to 2048 lines)"
