param(
    [string]$OutDir = "out-min",
    [string]$GodotPath = "",
    [switch]$SkipRustBuild
)
# うつしみらーMin (UtsushiMirrorMin) を Linux (x86_64) 向けに、この Windows の PC から書き出す。
# 要るもの:
#   - Rust の x86_64-unknown-linux-gnu ターゲット (rustup target add x86_64-unknown-linux-gnu)
#   - cargo-zigbuild と zig (Linux 用の .so を Windows で作るため。pip install ziglang / cargo install cargo-zigbuild)
#   - Godot 4.7.2 の書き出しテンプレート (Linux 用の linux_release.x86_64 が入ったもの)
# 書き出した後は、フォルダごと Linux へ写して run_min.sh で起動する (min/README.md)。

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot
try {
    if ($GodotPath -eq "") {
        $candidates = @(
            "D:\portableSoft\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe",
            "D:\portableSoft\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64.exe"
        )
        $GodotPath = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $GodotPath) {
            $cmd = Get-Command godot4, godot -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cmd) { $GodotPath = $cmd.Source }
        }
    }
    if (-not $GodotPath) { throw "Godot 4.7 executable not found. Pass -GodotPath <path>." }

    # 古い glibc の Linux でも動くように、glibc 2.31 (Ubuntu 20.04 / Debian 11 相当) に合わせて作る
    $target = "x86_64-unknown-linux-gnu"
    $zigTarget = "$target.2.31"
    if (-not $SkipRustBuild) {
        # zig が PATH に無ければ、pip で入れた ziglang の zig.exe を使う
        if (-not $env:CARGO_ZIGBUILD_ZIG_PATH -and -not (Get-Command zig -ErrorAction SilentlyContinue)) {
            $zigExe = & python -c "import ziglang,os;print(os.path.join(os.path.dirname(ziglang.__file__),'zig.exe'))" 2>$null
            if ($LASTEXITCODE -eq 0 -and $zigExe -and (Test-Path $zigExe)) { $env:CARGO_ZIGBUILD_ZIG_PATH = $zigExe }
        }
        Write-Host "[1/5] Building Linux binaries with cargo-zigbuild (--release)..." -ForegroundColor Cyan
        & cargo zigbuild --release --target $zigTarget -p vrm-gdext -p vrm-cli -p vrm-mcp
        if ($LASTEXITCODE -ne 0) { throw "cargo zigbuild failed (cargo-zigbuild と zig は入っていますか)" }
    } else {
        Write-Host "[1/5] Skipping Rust build (-SkipRustBuild)." -ForegroundColor Yellow
    }
    $relDir = Join-Path $RepoRoot "target\$target\release"
    $so = Join-Path $relDir "libvrm_gdext.so"
    if (-not (Test-Path $so)) { throw "Missing $so" }

    Write-Host "[2/5] Staging libvrm_gdext.so into godot/bin/..." -ForegroundColor Cyan
    $gdBinDir = Join-Path $RepoRoot "godot\bin"
    New-Item -ItemType Directory -Force -Path $gdBinDir | Out-Null
    Copy-Item $so (Join-Path $gdBinDir "libvrm_gdext.so") -Force

    Write-Host "[3/5] Refreshing Godot resource cache (--import)..." -ForegroundColor Cyan
    & $GodotPath --path godot --headless --import
    if ($LASTEXITCODE -ne 0) { throw "Godot --import failed with code $LASTEXITCODE" }

    Write-Host "[4/5] Exporting 'Linux Min'..." -ForegroundColor Cyan
    $absOutDir = if ([System.IO.Path]::IsPathRooted($OutDir)) { $OutDir } else { Join-Path $RepoRoot $OutDir }
    if (Test-Path $absOutDir) {
        Get-ChildItem $absOutDir -Force |
            Where-Object { $_.Name -notin @("screenshots", "recordings") } |
            Remove-Item -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $absOutDir | Out-Null
    $absOutDir = (Resolve-Path $absOutDir).Path
    $bin = Join-Path $absOutDir "UtsushiMirrorMin.x86_64"
    & $GodotPath --path godot --headless --export-release "Linux Min" $bin
    if ($LASTEXITCODE -ne 0) { throw "Godot --export-release failed with exit code $LASTEXITCODE" }
    if (-not (Test-Path $bin)) { throw "Expected exported binary was not created: $bin" }

    Write-Host "[5/5] Staging tools and assets..." -ForegroundColor Cyan
    Copy-Item (Join-Path $relDir "vrmviewer-cli") (Join-Path $absOutDir "vrmviewer-cli") -Force
    Copy-Item (Join-Path $relDir "vrmviewer-mcp") (Join-Path $absOutDir "vrmviewer-mcp") -Force
    # 起動スクリプトは LF のまま写す
    $runSh = [System.IO.File]::ReadAllText((Join-Path $RepoRoot "min\run_min.sh")).Replace("`r`n", "`n")
    [System.IO.File]::WriteAllText((Join-Path $absOutDir "run_min.sh"), $runSh, (New-Object System.Text.UTF8Encoding $false))
    Copy-Item (Join-Path $RepoRoot "min\README.md") (Join-Path $absOutDir "README.md") -Force
    Copy-Item (Join-Path $RepoRoot "min\examples") (Join-Path $absOutDir "examples") -Recurse -Force

    $dstAnimDir = Join-Path $absOutDir "assets\animations"
    New-Item -ItemType Directory -Force -Path $dstAnimDir | Out-Null
    Copy-Item (Join-Path $RepoRoot "assets\animations\*.vrma") $dstAnimDir -Force
    Get-ChildItem (Join-Path $RepoRoot "assets\animations") -Directory | ForEach-Object {
        Copy-Item $_.FullName $dstAnimDir -Recurse -Force
    }
    $dstLicDir = Join-Path $absOutDir "assets\licenses"
    New-Item -ItemType Directory -Force -Path $dstLicDir | Out-Null
    Copy-Item (Join-Path $RepoRoot "assets\licenses\*") $dstLicDir -Recurse -Force
    $dstSampleDir = Join-Path $absOutDir "assets\samples"
    New-Item -ItemType Directory -Force -Path $dstSampleDir | Out-Null
    $manifestFile = Join-Path $RepoRoot "assets\samples\models.json"
    if (Test-Path $manifestFile) { Copy-Item $manifestFile (Join-Path $dstSampleDir "models.json") -Force }
    foreach ($sampleSub in @("MikagamiEi", "MikagamiSho", "卯月ミラ", "AsorGekki")) {
        $srcSampleSub = Join-Path $RepoRoot ("assets\samples\" + $sampleSub)
        if (Test-Path $srcSampleSub) { Copy-Item $srcSampleSub $dstSampleDir -Recurse -Force }
    }
    Copy-Item (Join-Path $RepoRoot "LICENSE") (Join-Path $absOutDir "LICENSE") -Force
    Copy-Item (Join-Path $RepoRoot "VRM-model_license.md") (Join-Path $absOutDir "VRM-model_license.md") -Force

    Write-Host "Export complete: $absOutDir" -ForegroundColor Green
    Write-Host "Linux へ写したら: chmod +x UtsushiMirrorMin.x86_64 run_min.sh vrmviewer-cli vrmviewer-mcp" -ForegroundColor Green
} finally {
    Pop-Location
}
