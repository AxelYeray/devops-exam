# Uso (PowerShell): .\scripts\smoke-test.ps1 http://<alb-dns>
param([Parameter(Mandatory=$true)][string]$Base)
$fail = $false
$paths = '/health','/ecs/health','/lambda/health','/api/clientes','/api/clientes/1','/api/productos','/api/productos/1','/api/info','/api/pedidos','/api/pedidos/1','/api/reportes','/api/reportes/ventas-mensuales'
foreach ($p in $paths) {
  try { $r = Invoke-WebRequest -UseBasicParsing -Uri "$Base$p"; $code = $r.StatusCode } catch { $code = $_.Exception.Response.StatusCode.value__; $fail = $true }
  "{0,-36} {1}" -f $p, $code
}
if ((Invoke-RestMethod "$Base/ecs/health").servicio -ne 'app-ecs') { 'ECS health no identifica al servicio'; $fail = $true }
if ((Invoke-RestMethod "$Base/lambda/health").servicio -ne 'app-lambda') { 'Lambda health no identifica al servicio'; $fail = $true }
if ($fail) { 'SMOKE TEST FALLO'; exit 1 } else { 'SMOKE TEST OK' }
