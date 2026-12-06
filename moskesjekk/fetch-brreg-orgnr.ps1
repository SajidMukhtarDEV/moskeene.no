# Henter hjemmeside og aktiv styreleder fra Brreg (UTF-8 uten BOM)
# SIKKERHETSREGEL: Overskriver ALDRI moskeer som har bekreftet styreleder (bekreftet: true).

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http

$oe = [char]0x00F8
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$client = New-Object System.Net.Http.HttpClient
$client.DefaultRequestHeaders.Add("User-Agent", "Moskeene.no/1.0")
$client.Timeout = [TimeSpan]::FromSeconds(15)

function Get-Utf8Json([string]$url) {
    try {
        $resp = $client.GetAsync($url).GetAwaiter().GetResult()
        if (-not $resp.IsSuccessStatusCode) { return $null }
        $bytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Get-AktivStyreleder($rollerJson) {
    if (-not $rollerJson -or -not $rollerJson.rollegrupper) { return $null }
    foreach ($rg in $rollerJson.rollegrupper) {
        if ($rg.type -and $rg.type.kode -eq 'STYR' -and $rg.roller) {
            foreach ($r in $rg.roller) {
                $erAktiv = -not ($r.fratraadt -eq $true)
                if ($r.type -and $r.type.kode -eq 'LEDE' -and $erAktiv -and $r.person -and $r.person.navn) {
                    $p = $r.person.navn
                    $deler = @($p.fornavn, $p.mellomnavn, $p.etternavn) | Where-Object { $_ -and $_.Trim() }
                    return ($deler -join ' ').Trim()
                }
            }
        }
    }
    return $null
}

$bekreftedeMap = @{}
$pubPath = Join-Path $PSScriptRoot "..\data\publisert-moskeer.json"
if (Test-Path $pubPath) {
    $pubRaw = [System.IO.File]::ReadAllText($pubPath, [System.Text.Encoding]::UTF8)
    $pubData = $pubRaw | ConvertFrom-Json
    foreach ($fylke in $pubData.fylker.PSObject.Properties.Name) {
        foreach ($pm in $pubData.fylker.$fylke) {
            $erBekr = ($pm.styrelederBekreftet -eq $true) -or ($pm.kontakt -and $pm.kontakt.styreleder -and $pm.kontakt.styreleder.bekreftet -eq $true)
            if ($erBekr -and $pm.orgnr) {
                $navn = if ($pm.kontakt -and $pm.kontakt.styreleder -and $pm.kontakt.styreleder.navn) { $pm.kontakt.styreleder.navn } else { $pm.styreleder }
                if ($navn) { $bekreftedeMap[$pm.orgnr] = $navn }
            }
        }
    }
}

$jsonPath = Join-Path $PSScriptRoot "upublisert-moskeer.json"
if (-not (Test-Path $jsonPath)) {
    $jsonPath = Join-Path $PSScriptRoot "..\data\upublisert-moskeer.json"
}
$raw = [System.IO.File]::ReadAllText($jsonPath, [System.Text.Encoding]::UTF8)
$data = $raw | ConvertFrom-Json

$antallLedere = 0
$antallNett = 0
$antallBeskyttet = 0

foreach ($fylke in $data.fylker.PSObject.Properties.Name) {
    $nyListe = @()
    foreach ($m in $data.fylker.$fylke) {
        $org = $m.orgnr
        $leder = $m.styreleder
        $nett = $m.nettside
        $erBekreftet = ($m.styrelederBekreftet -eq $true) -or $bekreftedeMap.ContainsKey($org)

        if ($erBekreftet) {
            if ($bekreftedeMap.ContainsKey($org)) { $leder = $bekreftedeMap[$org] }
            $antallBeskyttet++
        } else {
            $enhet = Get-Utf8Json "https://data.brreg.no/enhetsregisteret/api/enheter/$org"
            if ($enhet -and $enhet.hjemmeside) { $nett = $enhet.hjemmeside.Trim() }

            $roller = Get-Utf8Json "https://data.brreg.no/enhetsregisteret/api/enheter/$org/roller"
            $brregLeder = Get-AktivStyreleder $roller
            if ($brregLeder) { $leder = $brregLeder }
        }

        if ($leder) { $antallLedere++ }
        if ($nett) { $antallNett++ }

        $nyObj = [ordered]@{
            orgnr = $m.orgnr
            navn = $m.navn
            kommune = $m.kommune
            fylke = $m.fylke
            adresse = $m.adresse
            styreleder = $leder
            styrelederBekreftet = $erBekreftet
            nettside = $nett
            status = "ikke_publisert"
        }
        $nyListe += $nyObj
    }
    $data.fylker.$fylke = $nyListe
}

$data.sistOppdatert = (Get-Date -Format "yyyy-MM-dd")
$data.beskrivelse = "Komplett register over registrerte moskeer og muslimske trossamfunn i Norge med aktiv styreleder og hjemmeside fra Br$oe" + "nn$oe" + "ysundregistrene (bekreftede navn beskyttes mot overskriving)."

$utJson = $data | ConvertTo-Json -Depth 10
[System.IO.File]::WriteAllText($jsonPath, $utJson, $utf8NoBom)

$altPath = Join-Path $PSScriptRoot "..\data\upublisert-moskeer.json"
if ((Test-Path (Split-Path $altPath -Parent)) -and ($altPath -ne $jsonPath)) {
    [System.IO.File]::WriteAllText($altPath, $utJson, $utf8NoBom)
}

$client.Dispose()

Write-Host "FERDIG!"
Write-Host "Funnet/beholdt styreleder for: $antallLedere moskeer ($antallBeskyttet manuelt bekreftede beskyttet mot Brreg)"
Write-Host "Funnet hjemmeside for: $antallNett moskeer"
