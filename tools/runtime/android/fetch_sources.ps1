$ErrorActionPreference = "Stop"

$runtimeDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$downloadsDir = Join-Path $runtimeDir "downloads"
$sourcesDir = Join-Path $runtimeDir "sources"

New-Item -ItemType Directory -Force -Path $downloadsDir | Out-Null
New-Item -ItemType Directory -Force -Path $sourcesDir | Out-Null

# Each item lists mirror URLs serving the identical release tarball.
# busybox.net was unreachable from GitHub runners (connection timeouts on
# 2026-12-08), so well-known source mirrors are tried before it.
# Every download is SHA256-verified; a mirror serving different bytes is
# rejected and the next URL is tried.
$items = @(
    @{
        Name = "busybox-1.38.0"
        Urls = @(
            "https://downloads.yoctoproject.org/mirror/sources/busybox-1.38.0.tar.bz2",
            "https://sources.buildroot.net/busybox/busybox-1.38.0.tar.bz2",
            "https://distfiles.alpinelinux.org/distfiles/edge/busybox-1.38.0.tar.bz2",
            "https://busybox.net/downloads/busybox-1.38.0.tar.bz2"
        )
        Archive = "busybox-1.38.0.tar.bz2"
        Sha256 = "34F9EA6FF8636F2C9241153B9114EEFA9E65674A45318AE1EF95BB5F31C53BB2"
        Extracted = "busybox-1.38.0"
    },
    @{
        Name = "termux-proot-v5.1.107.78"
        Urls = @(
            "https://github.com/termux/proot/archive/refs/tags/v5.1.107.78.tar.gz",
            "https://codeload.github.com/termux/proot/tar.gz/refs/tags/v5.1.107.78"
        )
        Archive = "termux-proot-v5.1.107.78.tar.gz"
        Sha256 = "F3377BA49DCD833370420C34C5081B4C243ECBB85B2A9881A4F4586012599AFA"
        Extracted = "proot-5.1.107.78"
    },
    @{
        Name = "talloc-2.4.3"
        Urls = @(
            "https://www.samba.org/ftp/talloc/talloc-2.4.3.tar.gz",
            "https://download.samba.org/pub/talloc/talloc-2.4.3.tar.gz"
        )
        Archive = "talloc-2.4.3.tar.gz"
        Sha256 = "DC46C40B9F46BB34DD97FE41F548B0E8B247B77A918576733C528E83ABD854DD"
        Extracted = "talloc-2.4.3"
    },
    @{
        Name = "bash-5.2.37"
        Urls = @(
            "https://ftp.gnu.org/gnu/bash/bash-5.2.37.tar.gz",
            "https://mirrors.kernel.org/gnu/bash/bash-5.2.37.tar.gz",
            "https://ftpmirror.gnu.org/gnu/bash/bash-5.2.37.tar.gz"
        )
        Archive = "bash-5.2.37.tar.gz"
        Sha256 = "9599B22ECD1D5787AD7D3B7BF0C59F312B3396D1E281175DD1F8A4014DA621FF"
        Extracted = "bash-5.2.37"
    }
)

foreach ($item in $items) {
    $archivePath = Join-Path $downloadsDir $item.Archive
    Write-Host "Downloading $($item.Name)"
    $downloaded = $false
    foreach ($url in $item.Urls) {
        for ($attempt = 1; $attempt -le 2; $attempt++) {
            try {
                Invoke-WebRequest -Uri $url -OutFile $archivePath -TimeoutSec 60
                $actualSha256 = (Get-FileHash -Algorithm SHA256 -Path $archivePath).Hash.ToUpperInvariant()
                if ($actualSha256 -ne $item.Sha256) {
                    throw "$($item.Archive) SHA256 mismatch from ${url}: $actualSha256"
                }
                Write-Host "Downloaded $($item.Name) from $url"
                $downloaded = $true
                break
            } catch {
                Write-Host "Download attempt $attempt for $($item.Name) from $url failed: $($_.Exception.Message)"
                if (Test-Path $archivePath) { Remove-Item -LiteralPath $archivePath -Force }
                if ($attempt -lt 2) { Start-Sleep -Seconds 5 }
            }
        }
        if ($downloaded) { break }
    }
    if (-not $downloaded) {
        throw "Failed to download $($item.Name) from any mirror: $($item.Urls -join ', ')"
    }

    $extractPath = Join-Path $sourcesDir $item.Extracted
    if (Test-Path $extractPath) {
        Remove-Item -LiteralPath $extractPath -Recurse -Force
    }

    tar -xf $archivePath -C $sourcesDir
}
