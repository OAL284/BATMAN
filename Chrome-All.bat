@echo off
setlocal
set "CHROME_BAT=%~f0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -Command "$s=[IO.File]::ReadAllText($env:CHROME_BAT); & ([scriptblock]::Create(($s -split '(?m)^#BEGIN-PS',2)[1]))"
if errorlevel 1 (
    pause
    exit /b 1
)
exit /b
#BEGIN-PS
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$root=[Windows.Automation.AutomationElement]::RootElement
$all=[Windows.Automation.Condition]::TrueCondition
function Get-WindowsFor($names) {
    $ids=@(Get-Process -Name $names -ErrorAction SilentlyContinue | ForEach-Object Id)
    foreach($win in $root.FindAll('Children',$all)){
        if($win.Current.ProcessId -in $ids){ $win }
    }
}
function Get-Rows {
    $result=@{}
    foreach($g in $settings.FindAll('Descendants',$all)){
        if($g.Current.AutomationId -match '^SystemSettings_DefaultApps_App_(Machine|User)_Google Chrome([.a-z0-9+-]+?)(DefaultAssociation|ChooseDefault)_ButtonEntityItem$'){
            $key=$Matches[2]
            $button=$g.FindFirst('Descendants',[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,'EntityItemButton'))
            if($button -and $button.Current.Name.StartsWith("$key,",[StringComparison]::OrdinalIgnoreCase)){$result[$key]=$button}
        }
    }
    return $result
}
function Test-Chrome($row){ return ($row -and $row.Current.Name -match '^[^,]+,\s*Google Chrome(,|$)') }
function Invoke-Button($button){ $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
function Set-Picker($key){
    foreach($dialog in (Get-WindowsFor @('OpenWith','ShellHost','SystemSettings','ApplicationFrameHost','ShellExperienceHost'))){
        if($dialog.Current.ClassName -like '*Dummy*'){continue}
        $items=$dialog.FindAll('Descendants',$all)
        $target='(?<![\w.+-])'+[regex]::Escape($key)+'(?![\w+-])'
        if($dialog.Current.Name -notmatch $target -and !($items | Where-Object {$_.Current.Name -match $target -and $_.Current.Name -notmatch ',' -and $_.Current.Name -ne $key -and $_.Current.AutomationId -notlike 'SystemSettings*'})){continue}
        $chrome=$items | Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::ListItem -and $_.Current.Name -match '^Google Chrome(,|$)'} | Select-Object -First 1
        if(!$chrome){continue}
        $choice=$chrome.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)
        $choice.Select()
        Start-Sleep -Milliseconds 200
        if(!$choice.Current.IsSelected){return}
        $ok=$dialog.FindAll('Descendants',$all) | Where-Object {
            $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and $_.Current.IsEnabled -and
            $_.Current.AutomationId -notlike 'SystemSettings*' -and
            ($_.Current.Name -in @('Set default','Set as default','ตั้งเป็นค่าเริ่มต้น','กำหนดเป็นค่าเริ่มต้น','ตั้งค่าเริ่มต้น') -or $_.Current.AutomationId -in @('OkButton','SetDefaultButton','ConfirmButton'))
        }
        if(@($ok).Count -eq 1){Invoke-Button $ok}
        return
    }
}
try {
    $scope='Machine'
    if(!(Test-Path 'HKLM:\SOFTWARE\Clients\StartMenuInternet\Google Chrome\Capabilities')){$scope='User'}
    Write-Host 'กำลังตั้งค่าทุกรายการ รวมถึงอีเมลและโทรศัพท์ กรุณาเปิดหน้าตั้งค่าค้างไว้'
    Start-Process "ms-settings:defaultapps?registeredApp${scope}=Google%20Chrome"
    for($i=0;$i -lt 24;$i++){
        Start-Sleep -Milliseconds 500
        foreach($settings in (Get-WindowsFor @('ApplicationFrameHost','SystemSettings'))){
            $rows=Get-Rows
            if($rows.ContainsKey('.html')){break}
        }
        if($rows -and $rows.ContainsKey('.html')){break}
    }
    if(!$rows -or !$rows.ContainsKey('.html')){throw 'Cannot read the Chrome defaults page. Open Settings > Apps > Default apps > Google Chrome.'}
    Start-Sleep -Milliseconds 800
        $required='.htm .html .mhtml .pdf .shtml .svg .webp .xht .xhtml GOOGLE-CHROME HTTP HTTPS MAILTO MMS SMS TEL WEBCAL'.Split(' ')
    function Read-Page {
        $status=@{}
        foreach($anchor in @('.html','.webp','HTTPS','SMS','WEBCAL')){
            $page=Get-Rows
            foreach($k in $page.Keys){$status[$k]=Test-Chrome $page[$k]}
            if($page[$anchor]){
                try {$page[$anchor].GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()} catch {}
                Start-Sleep -Milliseconds 300
            }
        }
        $page=Get-Rows
        foreach($k in $page.Keys){$status[$k]=Test-Chrome $page[$k]}
        return $status
    }
    $initial=Read-Page
    $keys=@($required)+@($initial.Keys | Where-Object {$_ -notin $required})
    Write-Host "Checking $($keys.Count) entries. Leave Settings in front."
    function Wait-ForPicker {
        if(Get-Process OpenWith -ErrorAction SilentlyContinue){
            Write-Host 'กรุณาเลือก Google Chrome แล้วกด ตั้งเป็นค่าเริ่มต้น ในหน้าต่างที่เปิดอยู่ หรือปิดหน้าต่างนั้นเพื่อข้าม' -ForegroundColor Yellow
            for($wait=0;(Get-Process OpenWith -ErrorAction SilentlyContinue);$wait++){
                if($wait -ge 300){throw "Close the pending app picker and retry."}
                Start-Sleep -Milliseconds 600
                if(!$settings.Current.ProcessId){throw 'Settings closed.'}
            }
            Start-Sleep -Milliseconds 700
        }
    }
    if($keys | Where-Object {!$initial[$_]}){Wait-ForPicker}
    foreach($key in $keys){
        try {
            $row=(Get-Rows)[$key]
            if(!$row){$null=Read-Page; $row=(Get-Rows)[$key]}
            if(Test-Chrome $row){Write-Host "OK  $key"; continue}
            if(!$row){Write-Warning "Missing row: $key"; continue}
            Write-Host "กำลังตั้งค่า $key หากมีหน้าต่างขึ้นมา ให้เลือก Google Chrome แล้วกด ตั้งเป็นค่าเริ่มต้น"
            try {$row.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()}catch{}
            Start-Sleep -Milliseconds 300
            Wait-ForPicker
            if(Test-Chrome ((Get-Rows)[$key])){continue}
            Invoke-Button $row
            for($n=0;$n -lt 25;$n++){
                Start-Sleep -Milliseconds 450
                if(Test-Chrome ((Get-Rows)[$key])){Write-Host "OK  $key";break}
                if($n -in 0,2,6,12){try {Set-Picker $key}catch{Write-Warning $_.Exception.Message}}
            }
            if($n -eq 25){Wait-ForPicker; if(!(Test-Chrome ((Get-Rows)[$key]))){Write-Warning "Not confirmed: $key"}}
        } catch {if($_.Exception.Message -match "pending app picker|Settings closed"){throw}; Write-Warning "$key - $($_.Exception.Message)"}
    }
    $final=Read-Page
    $left=@($keys | Where-Object {!$final[$_]})
    Write-Host "Google Chrome verified: $($keys.Count-$left.Count)/$($keys.Count)"
    if($left.Count){Write-Warning "Not verified: $($left -join ', ')"; exit 1}
    Write-Host "All entries are set to Google Chrome." -ForegroundColor Green
    Start-Sleep -Seconds 4
} catch {Write-Host $_.Exception.Message $_.ScriptStackTrace -ForegroundColor Yellow; exit 1}