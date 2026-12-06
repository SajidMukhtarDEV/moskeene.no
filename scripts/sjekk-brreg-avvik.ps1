# Read-only avvikssjekk mellom lagrede styreledere i publisert-moskeer.json og Brreg.
# Endrer ALDRI noen filer eller bekreftede navn/telefonnumre.

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http

$oe = [char]0x00F8
$OE = [char]0x00D8
$aa = [char]0x00E5
$ae = [char]0x00E6
$BrregNavnLabel = "Br$oe" + "nn$oe" + "ysundregistrene"

$pubPath = Join-Path $PSScriptRoot "..\data\publisert-moskeer.json"
if (-not (Test-Path $pubPath)) {
    Write-Error "Fant ikke $pubPath"
    exit 1
}

$raw = [System.IO.File]::ReadAllText($pubPath, [System.Text.Encoding]::UTF8)
$data = $raw | ConvertFrom-Json

$client = New-Object System.Net.Http.HttpClient
$client.DefaultRequestHeaders.Add("User-Agent", "Moskeene.no-Avvikssjekk/1.0")
$client.Timeout = [TimeSpan]::FromSeconds(15)

function Normaliser-Navn([string]$s) {
    if (-not $s) { return "" }
    return (($s.ToLowerInvariant() -replace '\s+', ' ').Trim())
}

function Hent-AktivBrregStyreleder([string]$orgnr) {
    try {
        $url = "https://data.brreg.no/enhetsregisteret/api/enheter/$orgnr/roller"
        $resp = $client.GetAsync($url).GetAwaiter().GetResult()
        if (-not $resp.IsSuccessStatusCode) {
            return @{ ok = $false; feil = "HTTP $([int]$resp.StatusCode)"; navn = $null }
        }
        $bytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $json = [System.Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        if (-not $json.rollegrupper) { return @{ ok = $true; feil = $null; navn = $null } }

        foreach ($rg in $json.rollegrupper) {
            if ($rg.type -and $rg.type.kode -eq 'STYR' -and $rg.roller) {
                foreach ($r in $rg.roller) {
                    $erAktiv = -not ($r.fratraadt -eq $true)
                    if ($r.type -and $r.type.kode -eq 'LEDE' -and $erAktiv -and $r.person -and $r.person.navn) {
                        $p = $r.person.navn
                        $deler = @($p.fornavn, $p.mellomnavn, $p.etternavn) | Where-Object { $_ -and $_.Trim() }
                        return @{ ok = $true; feil = $null; navn = ($deler -join ' ').Trim() }
                    }
                }
            }
        }
        return @{ ok = $true; feil = $null; navn = $null }
    } catch {
        return @{ ok = $false; feil = $_.Exception.Message; navn = $null }
    }
}

$totalt = 0
$samsvar = 0
$manglerIBrreg = 0
$nettFeil = 0
$avvik = @()

Write-Host ""
Write-Host "=== AVVIKSSJEKK MOT BR$OE`NN$OE`YSUNDREGISTRENE (KUN LESING - INGENTING ENDRES) ===" -ForegroundColor Cyan
Write-Host ""

foreach ($fylke in $data.fylker.PSObject.Properties.Name) {
    foreach ($m in $data.fylker.$fylke) {
        $totalt++
        $lokaltNavn = if ($m.kontakt -and $m.kontakt.styreleder -and $m.kontakt.styreleder.navn) {
            $m.kontakt.styreleder.navn
        } else {
            $m.styreleder
        }
        $erBekreftet = ($m.styrelederBekreftet -eq $true) -or ($m.kontakt -and $m.kontakt.styreleder -and $m.kontakt.styreleder.bekreftet -eq $true)
        $res = Hent-AktivBrregStyreleder $m.orgnr

        if (-not $res.ok) {
            $nettFeil++
            continue
        }

        if (-not $res.navn) {
            $manglerIBrreg++
            continue
        }

        if ((Normaliser-Navn $lokaltNavn) -eq (Normaliser-Navn $res.navn)) {
            $samsvar++
        } else {
            $avvik += [PSCustomObject]@{
                Moske     = $m.navn
                Orgnr     = $m.orgnr
                DittNavn  = if ($lokaltNavn) { $lokaltNavn } else { "(mangler)" }
                BrregNavn = $res.navn
                Status    = if ($erBekreftet) { "Bekreftet (l$aa" + "st)" } else { "Ikke bekreftet" }
            }
        }
    }
}

$client.Dispose()

if ($nettFeil -gt 0 -and ($samsvar + $avvik.Count + $manglerIBrreg) -eq 0) {
    Write-Host "[FEIL] Kunne ikke n$aa $BrregNavnLabel (nettverksfeil p$aa alle $nettFeil oppslag)." -ForegroundColor Red
} elseif ($avvik.Count -eq 0) {
    Write-Host "[OK] Ingen navneavvik funnet blant $totalt publiserte moskeer!" -ForegroundColor Green
} else {
    Write-Host "[AVVIK] Fant $($avvik.Count) moskeer der ditt lagrede navn avviker fra $BrregNavnLabel`:" -ForegroundColor Yellow
    Write-Host ""
    $avvik | Format-Table -AutoSize -Wrap
}

Write-Host "Oppsummering: Totalt=$totalt | Samsvar=$samsvar | Avvik=$($avvik.Count) | Mangler i Brreg=$manglerIBrreg | Nettfeil=$nettFeil" -ForegroundColor Cyan
Write-Host "Merk: Ingen filer ble endret av dette skriptet." -ForegroundColor DarkGray
