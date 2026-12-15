param(
  [string]$Url = "http://localhost:31080",
  [int]$Peticiones = 50
)
$conteo = @{}
for ($i = 1; $i -le $Peticiones; $i++) {
  try {
    $r = Invoke-WebRequest -Uri "$Url/color" -Method Post -Body '[]' -ContentType 'application/json' -UseBasicParsing -DisableKeepAlive -TimeoutSec 5
    $color = ($r.Content -replace '"','').Trim()
  } catch {
    $codigo = $null
    if ($_.Exception.Response) { $codigo = [int]$_.Exception.Response.StatusCode }
    if ($codigo) { $color = "error-$codigo" } else { $color = "sin-respuesta" }
  }
  if ($conteo.ContainsKey($color)) { $conteo[$color]++ } else { $conteo[$color] = 1 }
}
Write-Host "Resultado de $Peticiones peticiones a $Url/color"
$conteo.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object {
  $pct = [math]::Round(100 * $_.Value / $Peticiones, 1)
  "{0,-15} {1,4} peticiones  {2,6}%" -f $_.Key, $_.Value, $pct
}
