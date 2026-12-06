param(
  [string]$OrderApi = "http://localhost:8081",
  [string]$InventoryApi = "http://localhost:8082"
)
$ErrorActionPreference = "Stop"
$products = Invoke-RestMethod "$InventoryApi/api/v1/products"
if (-not $products -or $products.Count -lt 1) { throw "Inventory API returned no products." }
$item = $products | Where-Object { $_.availableQuantity -gt 0 } | Select-Object -First 1
if (-not $item) { throw "No product has available stock." }
$key = [guid]::NewGuid().ToString()
$body = @{ customerId = "SMOKE-TEST"; items = @(@{ productId = $item.productId; quantity = 1 }) } | ConvertTo-Json -Depth 5
$order = Invoke-RestMethod -Method Post -Uri "$OrderApi/api/v1/orders" -Headers @{ "Idempotency-Key" = $key } -ContentType "application/json" -Body $body
Write-Host "Created order $($order.id) with initial status $($order.status). Polling for inventory outcome..."
for ($attempt = 0; $attempt -lt 20; $attempt++) {
  Start-Sleep -Seconds 2
  $current = Invoke-RestMethod "$OrderApi/api/v1/orders/$($order.id)"
  if ($current.status -ne "PENDING_INVENTORY") { Write-Host "Final status: $($current.status)"; return }
}
throw "Order remained pending after 40 seconds. Check service health, Kafka, and consumer logs."
