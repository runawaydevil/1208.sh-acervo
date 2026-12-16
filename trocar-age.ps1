# Troca a chave age do 1208.sh pela híbrida pós-quântica (age1pq1, ML-KEM-768 + X25519).
#
#   pwsh -File trocar-age.ps1            troca de verdade e publica
#   pwsh -File trocar-age.ps1 -Ensaio    faz tudo numa cópia do acervo, sem 1Password e sem publicar
#
# A identidade nova vai só para o 1Password (nota segura, campo "identidade").
# Ela passa por um arquivo temporário, legível só por você, apagado no fim,
# porque o "proof age" confere a posse abrindo um teste com ele.
# Para abrir depois algo cifrado para a chave nova:
#   op read "op://Private/1208.sh age hibrida AAAA-MM-DD/identidade" | age -d -i - ARQUIVO.age
param(
    [string]$Cofre = 'Private',
    [switch]$Ensaio
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

function Passo($t) { Write-Host "`n== $t" -ForegroundColor Cyan }
function Ok($t) { Write-Host "  ok  $t" -ForegroundColor Green }

$acervo = $PSScriptRoot
$proofDir = Join-Path (Split-Path $acervo) 'proof-pablo'
$proof = Join-Path $proofDir 'proof.exe'
$env:PROOF_GPG = 'C:\Program Files\GnuPG\bin\gpg.exe'
$bash = 'C:\Program Files\Git\bin\bash.exe'
$data = Get-Date -Format 'yyyy-MM-dd'
$titulo = "1208.sh age hibrida $data"   # sem acento: o op recusa acento em op://

Passo 'Conferindo as ferramentas'
foreach ($c in 'age', 'age-keygen', 'git', 'ssh') {
    if (-not (Get-Command $c -ErrorAction SilentlyContinue)) { throw "falta o $c no PATH." }
}
if (-not (Test-Path $env:PROOF_GPG)) { throw "falta o gpg em $env:PROOF_GPG." }
$versao = (& age --version).Trim()
if ([version]($versao -replace '^v', '') -lt [version]'1.3.0') { throw "o age $versao não gera chave híbrida; atualize (winget upgrade FiloSottile.age)." }
Ok "age $versao"
if (Get-Command go -ErrorAction SilentlyContinue) {
    & go -C $proofDir build -trimpath -o $proof ./cmd/proof
    Ok 'proof.exe recompilado do código atual'
}
if (-not (Test-Path $proof)) { throw "falta $proof." }
if (-not $Ensaio) {
    if (-not (Get-Command op -ErrorAction SilentlyContinue)) { throw 'falta o 1Password CLI (op).' }
    if (-not (Test-Path $bash)) { throw "falta o Git Bash em $bash." }
    & op vault get $Cofre --format json | Out-Null
    Ok "1Password aberto, cofre $Cofre"
    $existe = $true
    try { & op item get $titulo --vault $Cofre --format json 2>$null | Out-Null } catch { $existe = $false }
    if ($existe) { throw "já existe no 1Password o item `"$titulo`"; apague ou renomeie antes." }
    if (git -C $acervo status --porcelain) { throw 'o acervo tem mudanças não publicadas; resolva antes.' }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('age-1208-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
& icacls $tmp /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" | Out-Null
$identidade = Join-Path $tmp 'identidade.txt'
try {
    if ($Ensaio) {
        Passo 'Copiando o acervo para o ensaio'
        $copia = Join-Path $tmp 'acervo'
        & git clone -q $acervo $copia
        $alvo = $copia
        Ok $copia
    } else {
        $alvo = $acervo
    }

    Passo 'Gerando a chave híbrida'
    & age-keygen -pq -o $identidade 2>$null
    $destinatario = (& age-keygen -y $identidade).Trim()
    if ($destinatario -notmatch '^age1pq1[0-9a-z]+$') { throw 'o age-keygen não devolveu uma chave age1pq1.' }
    $segredo = (Get-Content $identidade | Where-Object { $_ -match '^AGE-SECRET-KEY-PQ-1' } | Select-Object -First 1).Trim()
    if (-not $segredo) { throw 'não achei a identidade no arquivo gerado.' }
    Ok ("{0}…{1} ({2} caracteres)" -f $destinatario.Substring(0, 16), $destinatario.Substring($destinatario.Length - 8), $destinatario.Length)

    if (-not $Ensaio) {
        Passo 'Guardando a identidade no 1Password'
        $modelo = @{
            title    = $titulo
            category = 'SECURE_NOTE'
            fields   = @(
                @{ id = 'identidade'; label = 'identidade'; type = 'CONCEALED'; value = $segredo },
                @{ id = 'notesPlain'; label = 'notesPlain'; type = 'STRING'; purpose = 'NOTES'; value = "Chave age do 1208.sh registrada em $data.`nDestinatário (público):`n$destinatario`n`nPara abrir: op read `"op://$Cofre/$titulo/identidade`" | age -d -i - ARQUIVO.age" }
            )
        } | ConvertTo-Json -Depth 4 -Compress
        $criado = $modelo | & op item create --vault $Cofre --format json - | ConvertFrom-Json
        $modelo = $null
        $lido = ''
        try { $lido = (& op read "op://$Cofre/$($criado.id)/identidade").Trim() } catch { }
        if ($lido -ne $segredo) {
            & op item delete $criado.id --vault $Cofre --archive | Out-Null
            throw 'a identidade lida de volta do 1Password não bate; o item foi para o arquivo do 1Password e nada foi registrado no acervo.'
        }
        Ok "item `"$titulo`" no cofre $Cofre, lido de volta e conferido"
    }

    Passo 'Registrando no acervo (proof age confere que a identidade abre a chave)'
    Push-Location $alvo
    try { & $proof age -identidade $identidade $destinatario } finally { Pop-Location }
} finally {
    if (Test-Path $identidade) {
        $n = (Get-Item $identidade).Length
        [IO.File]::WriteAllBytes($identidade, (New-Object byte[] $n))
    }
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    $segredo = $null
}
Ok 'arquivo temporário da identidade apagado'

if ($Ensaio) {
    Write-Host "`nEnsaio terminou sem erro. Nada foi gravado no 1Password nem publicado." -ForegroundColor Green
    return
}

Passo 'Publicando'
& $bash (Join-Path $acervo 'publicar.sh')
& ssh skullserver systemctl start proof-1208
$noAr = (Invoke-WebRequest -UseBasicParsing -Headers @{ 'Cache-Control' = 'no-cache' } -Uri "https://1208.sh/age.txt?$(Get-Random)").Content
if ($noAr -notmatch [regex]::Escape($destinatario)) { throw 'publicado, mas https://1208.sh/age.txt ainda não mostra a chave nova; rode: ssh skullserver systemctl start proof-1208' }
Ok 'https://1208.sh/age.txt já mostra a chave nova'

Write-Host "`nPronto. A chave X25519 antiga foi retirada do registro (fica no histórico)." -ForegroundColor Green
Write-Host "Guarde a identidade antiga enquanto houver algo cifrado para ela. Faça o backup do 1Password agora."
