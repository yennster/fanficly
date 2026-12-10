# Checks Sync-StoreAddOns.ps1 against a fake Partner Center: pwsh ./Sync-StoreAddOns.Tests.ps1
# (windows-ci.yml runs it). Exits non-zero on the first failure.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script = Join-Path $PSScriptRoot 'Sync-StoreAddOns.ps1'
$committed = Join-Path $PSScriptRoot '..' '..' 'store' 'addons.json'
$failures = 0

function Assert($Condition, [string] $Message) {
  if (-not $Condition) { throw "Assertion failed: $Message" }
}

function New-Config([hashtable] $Overrides = @{}) {
  $addOn = [ordered]@{
    productId = 'supporter'; productType = 'Durable'; lifetime = 'Forever'
    contentType = 'OnlineDownload'; visibility = 'Public'; price = '4.99 USD'; priceTier = 'Tier1040'
    listings = [ordered]@{ 'en-us' = [ordered]@{ title = 'Fanficly Supporter'; description = 'Every color.' } }
  }
  foreach ($key in $Overrides.Keys) { $addOn[$key] = $Overrides[$key] }
  $path = Join-Path ([System.IO.Path]::GetTempPath()) "addons-$([guid]::NewGuid().ToString('N')).json"
  [ordered]@{ addOns = @($addOn) } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path
  return $path
}

# A fake API: answers from $Routes (path => object or scriptblock) and records calls.
function New-FakeApi([hashtable] $Routes) {
  $calls = [System.Collections.Generic.List[object]]::new()
  $api = {
    param([string] $Method, [string] $Path, $Body)
    $calls.Add([pscustomobject]@{ Method = $Method; Path = $Path; Body = $Body })
    $key = "$Method $Path"
    if ($Routes.ContainsKey($key)) {
      $answer = $Routes[$key]
      if ($answer -is [scriptblock]) { return & $answer $Body }
      return ($answer | ConvertTo-Json -Depth 20 | ConvertFrom-Json)
    }
    if ($Method -eq 'Get' -and $Path -like 'applications/*/listinappproducts*') { throw 'Response status code does not indicate success: 404 (Not Found).' }
    throw "unexpected $key"
  }.GetNewClosure()
  return [pscustomobject]@{ Api = $api; Calls = $calls }
}

function Test([string] $Name, [scriptblock] $Body) {
  try { & $Body; Write-Host "ok   $Name" }
  catch { Write-Host "FAIL $Name`n     $($_.Exception.Message)"; $script:failures++ }
}

$newSubmission = [ordered]@{
  id = 'sub1'; lifetime = 'Forever'; contentType = 'NotSet'; visibility = 'Public'
  pricing = [ordered]@{ priceId = 'Free'; marketSpecificPricings = @{} }; listings = [ordered]@{}
}

Test 'the committed file reads and names the Supporter add-on' {
  $file = Get-Content -LiteralPath $committed -Raw | ConvertFrom-Json
  $supporter = @($file.addOns | Where-Object productId -eq 'supporter')
  Assert ($supporter.Count -eq 1) 'one supporter add-on'
  Assert ($supporter[0].productType -eq 'Durable') 'durable'
  Assert ($supporter[0].lifetime -eq 'Forever') 'lifetime'
  Assert ($supporter[0].price -eq '4.99 USD') 'price'
  # SupporterUnlock.AddOnToken in Fanficly.Core is what the app looks for.
  $core = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' '..' 'src' 'Fanficly.Core' 'Settings' 'SupporterUnlock.cs') -Raw
  Assert ($core -match 'AddOnToken\s*=\s*"supporter"') 'the app looks for the same Product ID'
}

Test 'a typo fails before anything is sent' {
  foreach ($bad in @(@{ lifetime = 'Lifetime' }, @{ productType = 'Subscription' }, @{ priceTier = '4.99' },
      @{ productId = 'has spaces' }, @{ listings = @{} }, @{ visibility = 'Everyone' })) {
    $fake = New-FakeApi @{}
    $threw = $false
    try { & $script -Config (New-Config $bad) -Api $fake.Api -PollSeconds 0 | Out-Null } catch { $threw = $_.Exception.Message -match 'addons-.*\.json: ' }
    Assert $threw "rejects $($bad | ConvertTo-Json -Compress)"
    Assert ($fake.Calls.Count -eq 0) 'no call made'
  }
}

Test 'no price tier stops before the add-on is created' {
  $fake = New-FakeApi @{}
  $threw = $false
  try { & $script -Config (New-Config @{ priceTier = $null }) -Api $fake.Api -PollSeconds 0 | Out-Null }
  catch { $threw = $_.Exception.Message -match 'priceTier' }
  Assert $threw 'asks for the tier'
  Assert ($fake.Calls.Count -eq 0) 'nothing created'
}

Test 'a new add-on is created, filled in and committed' {
  $fake = New-FakeApi @{
    'Post inappproducts'                                  = [ordered]@{ id = '9NADDON'; productId = 'supporter'; productType = 'Durable' }
    'Post inappproducts/9NADDON/submissions'              = $newSubmission
    'Put inappproducts/9NADDON/submissions/sub1'          = { param($b) $b }
    'Post inappproducts/9NADDON/submissions/sub1/commit'  = @{ status = 'CommitStarted' }
    'Get inappproducts/9NADDON/submissions/sub1/status'   = @{ status = 'PreProcessing' }
  }
  $result = & $script -Config (New-Config) -Api $fake.Api -ProductId '9NAPP' -Submit -PollSeconds 0
  $create = $fake.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq 'inappproducts' }
  Assert ($create.Body.productId -eq 'supporter') 'product id'
  Assert ($create.Body.productType -eq 'Durable') 'durable'
  Assert (@($create.Body.applicationIds) -contains '9NAPP') 'for this app'
  $put = ($fake.Calls | Where-Object Method -eq 'Put').Body
  Assert ($put.lifetime -eq 'Forever') 'lifetime'
  Assert ($put.contentType -eq 'OnlineDownload') 'content type'
  Assert ($put.pricing.priceId -eq 'Tier1040') 'tier'
  Assert ($put.listings.'en-us'.title -eq 'Fanficly Supporter') 'title'
  Assert ($put.targetPublishMode -eq 'Immediate') 'publish mode'
  Assert (@($fake.Calls | Where-Object Path -like '*/commit').Count -eq 1) 'committed once'
  Assert ($result.Result -match 'submitted sub1 \(PreProcessing\)') "result: $($result.Result)"
}

Test 'without -Submit the submission stays a draft' {
  $fake = New-FakeApi @{
    'Post inappproducts'                         = [ordered]@{ id = '9NADDON'; productId = 'supporter'; productType = 'Durable' }
    'Post inappproducts/9NADDON/submissions'     = $newSubmission
    'Put inappproducts/9NADDON/submissions/sub1' = { param($b) $b }
  }
  $result = & $script -Config (New-Config) -Api $fake.Api -PollSeconds 0
  Assert (-not ($fake.Calls | Where-Object Path -like '*/commit')) 'not committed'
  Assert ($result.Result -eq 'draft sub1') "result: $($result.Result)"
}

Test '-WhatIf sends nothing' {
  $fake = New-FakeApi @{}
  $result = & $script -Config (New-Config) -Api $fake.Api -PollSeconds 0 -WhatIf
  Assert (-not ($fake.Calls | Where-Object Method -ne 'Get')) 'only reads'
  Assert ($result.Result -eq 'would create and submit') "result: $($result.Result)"
}

$existing = [ordered]@{
  id = '9NADDON'; productId = 'supporter'; productType = 'Durable'
  lastPublishedInAppProductSubmission = @{ id = 'live1' }
}
$listRoutes = @{
  'Get applications/TESTAPP/listinappproducts?top=100' = @{ value = @(@{ inAppProductId = '9NADDON' }) }
  'Get inappproducts/9NADDON'                         = $existing
}

Test 'a published add-on that matches is left alone' {
  $routes = $listRoutes.Clone()
  $routes['Get inappproducts/9NADDON/submissions/live1'] = [ordered]@{
    lifetime = 'Forever'; contentType = 'OnlineDownload'; visibility = 'Public'; pricing = @{ priceId = 'Tier1040' }
    listings = @{ 'en-us' = @{ title = 'Fanficly Supporter'; description = 'Every color.' } }
  }
  $fake = New-FakeApi $routes
  $result = & $script -Config (New-Config) -Api $fake.Api -Submit -PollSeconds 0
  Assert (-not ($fake.Calls | Where-Object Method -ne 'Get')) 'no writes'
  Assert ($result.Result -eq 'unchanged') "result: $($result.Result)"
}

Test 'a changed price makes a new submission from the published one' {
  $routes = $listRoutes.Clone()
  $routes['Get inappproducts/9NADDON/submissions/live1'] = [ordered]@{
    lifetime = 'Forever'; contentType = 'OnlineDownload'; visibility = 'Public'; pricing = @{ priceId = 'Tier1030' }
    listings = @{ 'en-us' = @{ title = 'Fanficly Supporter'; description = 'Every color.' } }
  }
  $routes['Post inappproducts/9NADDON/submissions'] = [ordered]@{
    id = 'sub2'; lifetime = 'Forever'; contentType = 'OnlineDownload'; visibility = 'Public'
    pricing = [ordered]@{ priceId = 'Tier1030' }; listings = [ordered]@{ 'en-us' = [ordered]@{ title = 'Fanficly Supporter'; description = 'Every color.'; icon = @{ fileName = 'icon.png' } } }
  }
  $routes['Put inappproducts/9NADDON/submissions/sub2'] = { param($b) $b }
  $fake = New-FakeApi $routes
  & $script -Config (New-Config) -Api $fake.Api -PollSeconds 0 | Out-Null
  Assert (-not ($fake.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq 'inappproducts' })) 'not created again'
  $put = ($fake.Calls | Where-Object Method -eq 'Put').Body
  Assert ($put.pricing.priceId -eq 'Tier1040') 'new tier'
  Assert ($put.listings.'en-us'.icon.fileName -eq 'icon.png') 'keeps what the file doesn''t set'
}

$pendingRecord = [ordered]@{ id = '9NADDON'; productId = 'supporter'; productType = 'Durable'; pendingInAppProductSubmission = @{ id = 'draft9' } }

Test 'a submission in certification is left alone' {
  $routes = $listRoutes.Clone()
  $routes['Get inappproducts/9NADDON'] = $pendingRecord
  $routes['Get inappproducts/9NADDON/submissions/draft9'] = @{ id = 'draft9'; status = 'Certification' }
  $fake = New-FakeApi $routes
  $result = & $script -Config (New-Config) -Api $fake.Api -Submit -PollSeconds 0
  Assert (-not ($fake.Calls | Where-Object Method -ne 'Get')) 'no writes'
  Assert ($result.Result -match 'draft9 is Certification') "result: $($result.Result)"
}

Test 'a draft left by an earlier run is filled in and committed, not duplicated' {
  $routes = $listRoutes.Clone()
  $routes['Get inappproducts/9NADDON'] = $pendingRecord
  $routes['Get inappproducts/9NADDON/submissions/draft9'] = [ordered]@{ id = 'draft9'; status = 'CommitFailed'; lifetime = 'Forever'; pricing = @{ priceId = 'Free' }; listings = @{} }
  $routes['Put inappproducts/9NADDON/submissions/draft9'] = { param($b) $b }
  $routes['Post inappproducts/9NADDON/submissions/draft9/commit'] = @{ status = 'CommitStarted' }
  $routes['Get inappproducts/9NADDON/submissions/draft9/status'] = @{ status = 'PreProcessing' }
  $fake = New-FakeApi $routes
  $result = & $script -Config (New-Config) -Api $fake.Api -Submit -PollSeconds 0
  Assert (-not ($fake.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq 'inappproducts/9NADDON/submissions' })) 'no second submission'
  $put = ($fake.Calls | Where-Object Method -eq 'Put').Body
  Assert ($put.pricing.priceId -eq 'Tier1040') 'tier filled in'
  Assert ($result.Result -match 'submitted draft9') "result: $($result.Result)"
}

Test 'a submission that failed certification fails the run' {
  $routes = $listRoutes.Clone()
  $routes['Get inappproducts/9NADDON'] = $pendingRecord
  $routes['Get inappproducts/9NADDON/submissions/draft9'] = @{ id = 'draft9'; status = 'CertificationFailed' }
  $fake = New-FakeApi $routes
  $message = ''
  try { & $script -Config (New-Config) -Api $fake.Api -Submit -PollSeconds 0 | Out-Null } catch { $message = $_.Exception.Message }
  Assert ($message -match 'CertificationFailed') "message: $message"
  Assert (-not ($fake.Calls | Where-Object Method -ne 'Get')) 'no writes'
}

Test 'add-ons on a second page are found' {
  $routes = @{
    'Get applications/TESTAPP/listinappproducts?top=100' = @{ value = @(@{ inAppProductId = 'OTHER' }); '@nextLink' = 'applications/TESTAPP/listinappproducts/?skip=100&top=100' }
    'Get applications/TESTAPP/listinappproducts/?skip=100&top=100' = @{ value = @(@{ inAppProductId = '9NADDON' }) }
    'Get inappproducts/OTHER' = @{ id = 'OTHER'; productId = 'something-else'; productType = 'Consumable' }
    'Get inappproducts/9NADDON' = $existing
    'Get inappproducts/9NADDON/submissions/live1' = [ordered]@{
      lifetime = 'Forever'; contentType = 'OnlineDownload'; visibility = 'Public'; pricing = @{ priceId = 'Tier1040' }
      listings = @{ 'en-us' = @{ title = 'Fanficly Supporter'; description = 'Every color.' } }
    }
  }
  $fake = New-FakeApi $routes
  $result = & $script -Config (New-Config) -Api $fake.Api -Submit -PollSeconds 0
  Assert ($result.Result -eq 'unchanged') "result: $($result.Result)"
}

Test 'a failed commit fails the run with the Store''s errors' {
  $fake = New-FakeApi @{
    'Post inappproducts'                                 = [ordered]@{ id = '9NADDON'; productId = 'supporter'; productType = 'Durable' }
    'Post inappproducts/9NADDON/submissions'             = $newSubmission
    'Put inappproducts/9NADDON/submissions/sub1'         = { param($b) $b }
    'Post inappproducts/9NADDON/submissions/sub1/commit' = @{ status = 'CommitStarted' }
    'Get inappproducts/9NADDON/submissions/sub1/status'  = @{ status = 'CommitFailed'; statusDetails = @{ errors = @(@{ code = 'InvalidParameterValue'; details = 'priceId' }) } }
  }
  $message = ''
  try { & $script -Config (New-Config) -Api $fake.Api -Submit -PollSeconds 0 | Out-Null } catch { $message = $_.Exception.Message }
  Assert ($message -match 'CommitFailed' -and $message -match 'InvalidParameterValue') "message: $message"
}

if ($failures) { Write-Host "$failures failed"; exit 1 }
Write-Host 'All passed'
