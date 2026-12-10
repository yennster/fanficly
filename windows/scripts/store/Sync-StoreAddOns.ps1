<#
.SYNOPSIS
  Creates the app's Store add-ons (Fanficly Supporter) from windows/store/addons.json
  and submits their listing, price and lifetime to Partner Center.

.DESCRIPTION
  The Windows half of apple/fastlane's `in_app_purchases` lane (RM-133). msstore
  doesn't manage add-ons, so this uses the documented Microsoft Store
  submission API (https://manage.devcenter.microsoft.com/v1.0/my/...):

    1. Gets an Entra ID token for the Partner Center app (client credentials).
    2. For each add-on in the file, finds it among the app's add-ons by Product
       ID, and creates it if it's missing (POST inappproducts). A Product ID
       can never be changed or reused, which is why it's read from the file.
    3. Compares the last published submission with the file (lifetime, content
       type, visibility, price tier, each language's title and description).
       When they match there's nothing to do.
    4. Otherwise creates a submission, fills those fields in, and with -Submit
       commits it, which sends it to certification; the add-on goes live once
       it passes. Without -Submit it stays a draft in Partner Center.

  An add-on with a submission already in progress (made in Partner Center, or
  a run that wasn't committed) is left alone: finish or delete that one first.
  Submissions this script makes should only be changed by running it again
  (Microsoft: a submission made with the API and then edited in Partner Center
  can no longer be committed by the API).

  Prices are tiers, not amounts. The Store's tier IDs are only listed in
  Partner Center (Pricing and availability > Markets and custom prices > view
  table, or the downloadable price tier CSV), so the file names the tier
  ("priceTier", like "Tier1012") next to the price it stands for ("price"),
  and the script refuses to submit while the tier is missing.

.PARAMETER Config
  Defaults to windows/store/addons.json.

.PARAMETER Submit
  Commit new submissions, sending them to certification.

.PARAMETER ProductId
  The Store ID of the app. Defaults to $env:STORE_PRODUCT_ID.

.EXAMPLE
  ./Sync-StoreAddOns.ps1 -WhatIf
  # Shows what would be created or submitted, changing nothing.

.EXAMPLE
  ./Sync-StoreAddOns.ps1 -Submit
#>
[CmdletBinding(SupportsShouldProcess)]
param(
  [string] $Config = (Join-Path $PSScriptRoot '..' '..' 'store' 'addons.json'),
  [switch] $Submit,
  [string] $ProductId = $env:STORE_PRODUCT_ID,
  [string] $TenantId = $env:AZURE_AD_TENANT_ID,
  [string] $ClientId = $env:AZURE_AD_APPLICATION_CLIENT_ID,
  [string] $ClientSecret = $env:AZURE_AD_APPLICATION_SECRET,
  # Tests pass a fake: { param($Method, $Path, $Body) ... }. Paths are relative to /v1.0/my/.
  [scriptblock] $Api,
  # Seconds between commit status checks (tests pass 0).
  [int] $PollSeconds = 10
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ApiRoot = 'https://manage.devcenter.microsoft.com/v1.0/my'
$Lifetimes = 'Forever', 'OneDay', 'ThreeDays', 'FiveDays', 'OneWeek', 'TwoWeeks', 'OneMonth', 'TwoMonths', 'ThreeMonths', 'SixMonths', 'OneYear'
$ContentTypes = 'NotSet', 'BookDownload', 'EMagazine', 'ENewspaper', 'MusicDownload', 'MusicStream', 'OnlineDataStorage', 'VideoDownload', 'VideoStream', 'Asp', 'OnlineDownload'
$Visibilities = 'Public', 'Hidden', 'Private'
# Partner Center's limits for add-on listings.
$MaxTitle = 100
$MaxDescription = 200

function Get-JsonProperty($Object, [string] $Name) {
  if ($null -eq $Object) { return $null }
  $property = $Object.PSObject.Properties[$Name]
  if ($null -eq $property) { return $null }
  return $property.Value
}

function Set-JsonProperty($Object, [string] $Name, $Value) {
  $property = $Object.PSObject.Properties[$Name]
  if ($null -ne $property) { $property.Value = $Value }
  else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Mask([string] $Value) {
  if ($env:GITHUB_ACTIONS -eq 'true' -and $Value) { Write-Host "::add-mask::$Value" }
}

# 1. Read and check the file, so a typo fails before anything is sent.
if (-not (Test-Path -LiteralPath $Config -PathType Leaf)) { throw "Add-on file not found: $Config" }
$file = Get-Content -LiteralPath $Config -Raw | ConvertFrom-Json
$addOns = @(Get-JsonProperty $file 'addOns')
if ($addOns.Count -eq 0) { throw "${Config}: expected { ""addOns"": [ ... ] }" }
foreach ($addOn in $addOns) {
  $id = Get-JsonProperty $addOn 'productId'
  if (-not ($id -is [string]) -or $id -notmatch '^[A-Za-z0-9._-]{1,100}$') { throw "${Config}: productId '$id' isn't a valid Product ID" }
  if ((Get-JsonProperty $addOn 'productType') -notin 'Durable', 'Consumable') { throw "${Config}: $id productType must be Durable or Consumable" }
  if ((Get-JsonProperty $addOn 'lifetime') -notin $Lifetimes) { throw "${Config}: $id lifetime must be one of $($Lifetimes -join ', ')" }
  if ((Get-JsonProperty $addOn 'contentType') -notin $ContentTypes) { throw "${Config}: $id contentType must be one of $($ContentTypes -join ', ')" }
  if ((Get-JsonProperty $addOn 'visibility') -notin $Visibilities) { throw "${Config}: $id visibility must be one of $($Visibilities -join ', ')" }
  $tier = Get-JsonProperty $addOn 'priceTier'
  if ($null -ne $tier -and "$tier" -notmatch '^(Free|Tier\d+)$') { throw "${Config}: $id priceTier must be Free or Tier<number> (Partner Center's price table)" }
  $listings = Get-JsonProperty $addOn 'listings'
  $languages = @(if ($listings) { $listings.PSObject.Properties | ForEach-Object { $_.Name } })
  if ($languages.Count -eq 0) { throw "${Config}: $id needs at least one listing language" }
  foreach ($lang in $languages) {
    $listing = Get-JsonProperty $listings $lang
    $title = Get-JsonProperty $listing 'title'
    $description = Get-JsonProperty $listing 'description'
    if (-not $title -or $title.Length -gt $MaxTitle) { throw "${Config}: $id $lang title must be 1 to $MaxTitle characters" }
    if (-not $description -or $description.Length -gt $MaxDescription) { throw "${Config}: $id $lang description must be 1 to $MaxDescription characters" }
  }
}

# Without a tier nothing can be submitted, so stop before creating anything.
foreach ($addOn in $addOns) {
  if ($addOn.priceTier) { continue }
  $message = "$($addOn.productId): set priceTier in $Config to the Partner Center tier for $($addOn.price) (Pricing and availability > view table, or the price tier CSV), then run this again."
  if ($WhatIfPreference) { Write-Warning $message } else { throw $message }
}

# 2. Sign in (unless a test passes its own API).
if (-not $Api) {
  $missing = @(
    @{ Name = 'STORE_PRODUCT_ID'; Value = $ProductId },
    @{ Name = 'AZURE_AD_TENANT_ID'; Value = $TenantId },
    @{ Name = 'AZURE_AD_APPLICATION_CLIENT_ID'; Value = $ClientId },
    @{ Name = 'AZURE_AD_APPLICATION_SECRET'; Value = $ClientSecret }
  ) | Where-Object { -not $_.Value } | ForEach-Object { $_.Name }
  if ($missing) { throw "Missing Partner Center settings: $($missing -join ', '). See windows/MICROSOFT_STORE.md." }
  Mask $ClientSecret
  $tokenResponse = Invoke-RestMethod -Method Post -Uri "https://login.microsoftonline.com/$TenantId/oauth2/token" `
    -ContentType 'application/x-www-form-urlencoded' -Body @{
      grant_type    = 'client_credentials'
      client_id     = $ClientId
      client_secret = $ClientSecret
      resource      = 'https://manage.devcenter.microsoft.com'
    }
  $token = Get-JsonProperty $tokenResponse 'access_token'
  if (-not $token) { throw 'Partner Center sign-in returned no access token.' }
  Mask $token
  $headers = @{ Authorization = "Bearer $token" }
  $Api = {
    param([string] $Method, [string] $Path, $Body)
    $arguments = @{ Method = $Method; Uri = "$ApiRoot/$Path"; Headers = $headers }
    if ($null -ne $Body) {
      $arguments.ContentType = 'application/json; charset=utf-8'
      $arguments.Body = $Body | ConvertTo-Json -Depth 64
    }
    Invoke-RestMethod @arguments
  }.GetNewClosure()
}
elseif (-not $ProductId) { $ProductId = 'TESTAPP' }

function Get-AppAddOns {
  # 404 means the app has none yet.
  $found = [System.Collections.Generic.List[object]]::new()
  $path = "applications/$ProductId/listinappproducts?top=100"
  while ($path) {
    try { $page = & $Api 'Get' $path $null }
    catch {
      $status = $null
      if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
      if ($status -eq 404 -or "$($_.Exception.Message)" -match '404') { break }
      throw
    }
    foreach ($entry in @(Get-JsonProperty $page 'value')) {
      $entryId = Get-JsonProperty $entry 'inAppProductId'
      if ($entryId) { $found.Add((& $Api 'Get' "inappproducts/$entryId" $null)) }
    }
    $next = Get-JsonProperty $page '@nextLink'
    # Relative to /v1.0/my/, like "applications/<id>/listinappproducts/?skip=100&top=100".
    $path = if ($next) { $next.TrimStart('/') } else { $null }
  }
  return $found
}

# What the file wants in a submission, compared field by field.
function Test-SubmissionMatches($Submission, $AddOn) {
  foreach ($field in 'lifetime', 'contentType', 'visibility') {
    if ((Get-JsonProperty $Submission $field) -ne (Get-JsonProperty $AddOn $field)) { return $false }
  }
  if ((Get-JsonProperty (Get-JsonProperty $Submission 'pricing') 'priceId') -ne (Get-JsonProperty $AddOn 'priceTier')) { return $false }
  $have = Get-JsonProperty $Submission 'listings'
  $want = Get-JsonProperty $AddOn 'listings'
  foreach ($lang in $want.PSObject.Properties.Name) {
    $listing = Get-JsonProperty $have $lang
    if (-not $listing) { return $false }
    foreach ($field in 'title', 'description') {
      if ((Get-JsonProperty $listing $field) -ne (Get-JsonProperty (Get-JsonProperty $want $lang) $field)) { return $false }
    }
  }
  return $true
}

# 3. Each add-on: create, compare, submit.
$results = [System.Collections.Generic.List[object]]::new()
$existing = @(Get-AppAddOns)
foreach ($addOn in $addOns) {
  $id = $addOn.productId
  $record = $existing | Where-Object { (Get-JsonProperty $_ 'productId') -eq $id } | Select-Object -First 1

  if (-not $record) {
    if (-not $PSCmdlet.ShouldProcess($id, "Create the $($addOn.productType) add-on")) {
      $results.Add([pscustomobject]@{ ProductId = $id; Result = 'would create and submit' })
      continue
    }
    $record = & $Api 'Post' 'inappproducts' ([ordered]@{
        applicationIds = @($ProductId)
        productId      = $id
        productType    = $addOn.productType
      })
    Write-Host "${id}: created add-on $(Get-JsonProperty $record 'id')"
  }
  elseif ((Get-JsonProperty $record 'productType') -ne $addOn.productType) {
    throw "${id}: Partner Center has it as $(Get-JsonProperty $record 'productType'), the file says $($addOn.productType). A product type can't be changed."
  }
  $storeId = Get-JsonProperty $record 'id'

  # A draft (this script's run without -Submit, or a commit that failed) is
  # filled in again and reused; one on its way through certification is left
  # alone; one that failed there has to be deleted in Partner Center first.
  $draft = $null
  $pending = Get-JsonProperty (Get-JsonProperty $record 'pendingInAppProductSubmission') 'id'
  if ($pending) {
    $draft = & $Api 'Get' "inappproducts/$storeId/submissions/$pending" $null
    $state = Get-JsonProperty $draft 'status'
    if ($state -notin 'PendingCommit', 'CommitFailed') {
      if ($state -match 'Failed') {
        $message = "${id}: submission $pending is $state. Delete it in Partner Center (or fix what the certification report says), then run this again."
        if ($WhatIfPreference) { Write-Warning $message } else { throw $message }
      }
      Write-Host "${id}: submission $pending is $state; leaving it to finish."
      $results.Add([pscustomobject]@{ ProductId = $id; Result = "left alone (submission $pending is $state)" })
      continue
    }
  }
  $published = Get-JsonProperty (Get-JsonProperty $record 'lastPublishedInAppProductSubmission') 'id'
  if ($published -and -not $draft) {
    $live = & $Api 'Get' "inappproducts/$storeId/submissions/$published" $null
    if (Test-SubmissionMatches $live $addOn) {
      Write-Host "${id}: already matches the file"
      $results.Add([pscustomobject]@{ ProductId = $id; Result = 'unchanged' })
      continue
    }
  }

  $action = if ($draft) { "Fill in draft submission $pending with the listing, price and lifetime from the file" } else { 'Create a submission with the listing, price and lifetime from the file' }
  if (-not $PSCmdlet.ShouldProcess($id, $action)) {
    $results.Add([pscustomobject]@{ ProductId = $id; Result = 'would submit' })
    continue
  }

  # A new submission starts as a copy of the last published one.
  $submission = if ($draft) { $draft } else { & $Api 'Post' "inappproducts/$storeId/submissions" $null }
  $submissionId = Get-JsonProperty $submission 'id'
  foreach ($field in 'lifetime', 'contentType', 'visibility') { Set-JsonProperty $submission $field $addOn.$field }
  Set-JsonProperty $submission 'targetPublishMode' 'Immediate'
  $pricing = Get-JsonProperty $submission 'pricing'
  if (-not $pricing) { $pricing = [pscustomobject]@{}; Set-JsonProperty $submission 'pricing' $pricing }
  Set-JsonProperty $pricing 'priceId' $addOn.priceTier
  $listings = Get-JsonProperty $submission 'listings'
  if (-not $listings) { $listings = [pscustomobject]@{}; Set-JsonProperty $submission 'listings' $listings }
  foreach ($lang in $addOn.listings.PSObject.Properties.Name) {
    $want = $addOn.listings.$lang
    $listing = Get-JsonProperty $listings $lang
    if (-not $listing) { $listing = [pscustomobject]@{}; Set-JsonProperty $listings $lang $listing }
    Set-JsonProperty $listing 'title' $want.title
    Set-JsonProperty $listing 'description' $want.description
  }
  $null = & $Api 'Put' "inappproducts/$storeId/submissions/$submissionId" $submission
  Write-Host "${id}: submission $submissionId filled in"

  if (-not $Submit) {
    Write-Host "${id}: left as a draft. Run this again with -Submit to send it to certification."
    $results.Add([pscustomobject]@{ ProductId = $id; Result = "draft $submissionId" })
    continue
  }
  $null = & $Api 'Post' "inappproducts/$storeId/submissions/$submissionId/commit" $null
  $state = 'CommitStarted'
  for ($i = 0; $i -lt 60 -and $state -eq 'CommitStarted'; $i++) {
    if ($PollSeconds -gt 0) { Start-Sleep -Seconds $PollSeconds }
    $status = & $Api 'Get' "inappproducts/$storeId/submissions/$submissionId/status" $null
    $state = Get-JsonProperty $status 'status'
  }
  if ($state -match 'Failed') {
    $details = Get-JsonProperty $status 'statusDetails'
    $errors = @(Get-JsonProperty $details 'errors') | Where-Object { $_ } | ForEach-Object { "$($_.code): $($_.details)" }
    throw "${id}: submission $submissionId is $state. $($errors -join '; ')"
  }
  Write-Host "${id}: submission $submissionId is $state (Partner Center shows its progress through certification)"
  $results.Add([pscustomobject]@{ ProductId = $id; Result = "submitted $submissionId ($state)" })
}

$results
