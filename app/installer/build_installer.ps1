# Installer yig'adi. Versiya pubspec.yaml dan olinadi.
#   .\installer\build_installer.ps1            - faqat yig'ish
#   .\installer\build_installer.ps1 -Publish   - yig'ib, GitHub Releases'ga chiqarish
# -Version va -UpdateFeed yangilanishni mahalliy sinash uchun.
param([switch]$Publish, [string]$Version, [string]$UpdateFeed)

$ErrorActionPreference = 'Stop'
$repo = 'Alfraganus/claude-session-monitor'
$app = Split-Path $PSScriptRoot -Parent
$ai = "$(Split-Path $app -Parent)\ai"
Push-Location $app
try {
    function Assert-Ok([string]$step) { if ($LASTEXITCODE -ne 0) { throw "$step bajarilmadi (kod $LASTEXITCODE)" } }

    if ($Publish -and ($Version -or $UpdateFeed)) { throw '-Publish bilan -Version yoki -UpdateFeed berilmaydi' }
    if (-not $Version) {
        $Version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+)').Groups[1].Value
    }
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Versiya noto'g'ri: '$Version'" }

    if ($Publish) {
        if (git status --porcelain) { throw "Commit qilinmagan o'zgarishlar bor" }
        git fetch --quiet origin; Assert-Ok 'git fetch'
        if ((git rev-parse HEAD) -ne (git rev-parse origin/main)) { throw "Joriy commit origin/main bilan bir xil emas, avval push qiling" }
        if (git ls-remote --tags origin "refs/tags/v$Version") { throw "v$Version allaqachon chiqarilgan, pubspec.yaml da versiyani oshiring" }
    }

    $python = "$ai\.venv\Scripts\python.exe"
    if (-not (Test-Path $python)) { python -m venv "$ai\.venv"; Assert-Ok 'Python muhiti' }
    & $python -m pip install --quiet --disable-pip-version-check -e "$ai[dev]"; Assert-Ok 'Python paketlari'
    & $python -m pytest -q "$ai\tests"; Assert-Ok 'AI testlari'
    & $python -m PyInstaller --noconfirm --clean --log-level ERROR --onedir --noconsole --name session_ai `
        --hidden-import session_ai.claude_api --hidden-import langchain_anthropic `
        --icon "$app\windows\runner\resources\app_icon.ico" `
        --paths $ai --distpath "$ai\dist" --workpath "$ai\build" --specpath "$ai\build" "$ai\run_session_ai.py"
    Assert-Ok 'PyInstaller'

    flutter test; Assert-Ok 'Testlar'
    flutter build windows --release --build-name $Version "--dart-define=APP_VERSION=$Version" "--dart-define=UPDATE_FEED=$UpdateFeed"
    Assert-Ok 'flutter build'

    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products * -property installationPath
    $crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory | Sort-Object FullName | Select-Object -Last 1
    if (-not $crt) { throw 'VC++ redist papkasi topilmadi' }
    New-Item -ItemType Directory -Force installer\vcruntime | Out-Null
    foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') { Copy-Item "$($crt.FullName)\$dll" installer\vcruntime -Force }

    $iscc = "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $iscc) { throw "Inno Setup 6 topilmadi (winget install JRSoftware.InnoSetup)" }
    & $iscc /Qp "/DAppVersion=$Version" installer\session_monitor.iss; Assert-Ok 'Inno Setup'

    $name = "SessiyaMonitori-Setup-$Version-x64.exe"
    $setup = "$app\installer\Output\$name"
    # O'rnatilgan ilovalar yangi versiyani shu fayldan biladi (lib\data\updater.dart)
    $feed = "$app\installer\Output\latest.json"
    $json = @{
        tag_name = "v$Version"
        assets   = @(@{
            name                 = $name
            browser_download_url = "https://github.com/$repo/releases/download/v$Version/$name"
            digest               = 'sha256:' + (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
        })
    } | ConvertTo-Json -Depth 3
    [IO.File]::WriteAllText($feed, $json)
    Write-Host "Tayyor: $setup"

    if ($Publish) {
        gh release create "v$Version" $setup $feed --repo $repo --target (git rev-parse HEAD) --title "Sessiya Monitori $Version" --generate-notes
        Assert-Ok 'gh release'
    }
}
finally { Pop-Location }
