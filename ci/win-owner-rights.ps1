# What NTFS does when a directory carries an ACE for OWNER RIGHTS (S-1-3-4)
# that leaves WRITE_DAC out: can the owner of a file still change its DACL,
# and what do the copy tools report.  C:\ort\stock is the same directory
# without that ACE.
$ErrorActionPreference = 'Continue'
$chars = (48..57) + (65..90) + (97..122)
$plain = (-join ($chars | Get-Random -Count 24 | ForEach-Object { [char]$_ })) + 'aB3!'
Write-Host "::add-mask::$plain"
$sec = ConvertTo-SecureString $plain -AsPlainText -Force

New-LocalGroup -Name proj | Out-Null
foreach ($u in 'm1', 'm2', 'm3') {
    New-LocalUser -Name $u -Password $sec -PasswordNeverExpires | Out-Null
    Add-LocalGroupMember -Group Users -Member $u
    Add-LocalGroupMember -Group proj -Member $u
}

New-Item -ItemType Directory -Force C:\ort\work, C:\ort\src, C:\ort\area, C:\ort\stock | Out-Null
Set-Content C:\ort\src\a.txt 'source'
icacls C:\ort\work /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
icacls C:\ort\src /grant '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
icacls C:\ort\area /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' 'proj:(OI)(CI)M' 'm3:(OI)(CI)(WDAC)' '*S-1-3-4:(OI)(CI)(RC)'
icacls C:\ort\stock /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' 'proj:(OI)(CI)M' 'm3:(OI)(CI)(WDAC)'
Write-Host '=== directories'
icacls C:\ort\area
icacls C:\ort\stock

$script:n = 0
function RunAs($user, $cmd) {
    $script:n++
    $bat = "C:\ort\work\t$($script:n).cmd"
    $out = "C:\ort\work\t$($script:n).txt"
    Set-Content -Path $bat -Encoding ascii -Value "@echo off`r`n$cmd > `"$out`" 2>&1`r`necho rc=%ERRORLEVEL% >> `"$out`""
    $cred = New-Object System.Management.Automation.PSCredential("$env:COMPUTERNAME\$user", $sec)
    Write-Host "=== [$user] $cmd"
    try {
        Start-Process -FilePath cmd.exe -ArgumentList '/c', $bat -Credential $cred `
            -WorkingDirectory 'C:\ort\work' -Wait -WindowStyle Hidden
    } catch {
        Write-Host "START FAILED: $_"
    }
    if (Test-Path $out) { Get-Content $out } else { Write-Host '(no output file)' }
}
function Show($path) {
    Write-Host "--- $path owner=$((Get-Acl $path).Owner)"
    icacls $path
}

# A file created with a security descriptor of the creator's own: does the
# OWNER RIGHTS entry of the directory still reach it?
Set-Content -Path C:\ort\work\mk.ps1 -Encoding ascii -Value @'
param($d, $p = '')
$me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
# name, descriptor: none / plain / protected, rights asked for at the open
function Make($name, $sd, $rights) {
    $fs = $null
    if ($sd -ne 'none') {
        $fs = New-Object System.Security.AccessControl.FileSecurity
        if ($sd -eq 'protected') { $fs.SetAccessRuleProtection($true, $false) }
        $fs.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'Allow')))
    }
    try {
        $s = New-Object System.IO.FileStream("$d\$p$name", [System.IO.FileMode]::CreateNew,
            [System.Security.AccessControl.FileSystemRights]$rights, [System.IO.FileShare]::None,
            4096, [System.IO.FileOptions]::None, $fs)
        $s.Close()
        "created $p$name (descriptor $sd, asked $rights)"
    } catch {
        "create $p$name failed (descriptor $sd, asked $rights): $($_.Exception.Message)"
    }
}
Make 'none-full.txt' 'none' 'FullControl'
Make 'none-write.txt' 'none' 'Write'
Make 'expl-full.txt' 'plain' 'FullControl'
Make 'expl.txt' 'plain' 'Write'
Make 'prot-full.txt' 'protected' 'FullControl'
Make 'prot.txt' 'protected' 'Write'
'@

RunAs m1 'whoami /groups | findstr /i proj'

foreach ($d in 'area', 'stock') {
    Write-Host "##### C:\ort\$d"
    RunAs m1 "cmd /c `"echo one>C:\ort\$d\f.txt`""
    Show "C:\ort\$d\f.txt"
    RunAs m1 "icacls C:\ort\$d\f.txt /grant Everyone:F"
    RunAs m1 "icacls C:\ort\$d\f.txt /inheritance:r"
    RunAs m1 "icacls C:\ort\$d\f.txt /remove proj"
    RunAs m1 "powershell -NoProfile -Command `"`$a = Get-Acl C:\ort\$d\f.txt; Set-Acl C:\ort\$d\f.txt `$a`""
    RunAs m2 "icacls C:\ort\$d\f.txt /grant Everyone:F"
    Show "C:\ort\$d\f.txt"
    RunAs m1 "cmd /c `"echo two>>C:\ort\$d\f.txt`""
    RunAs m2 "cmd /c `"echo three>>C:\ort\$d\f.txt`""
    RunAs m2 "type C:\ort\$d\f.txt"
    RunAs m1 "copy /y C:\ort\src\a.txt C:\ort\$d\copy.txt"
    RunAs m1 "xcopy /y /o C:\ort\src\a.txt C:\ort\$d\xo\"
    RunAs m1 "robocopy C:\ort\src C:\ort\$d\rc a.txt /NJH /NP /R:0 /W:0"
    RunAs m1 "robocopy C:\ort\src C:\ort\$d\rcsec a.txt /SEC /NJH /NP /R:0 /W:0"
    RunAs m1 "robocopy C:\ort\src C:\ort\$d\rcall a.txt /COPY:DATSO /NJH /NP /R:0 /W:0"
    RunAs m1 "robocopy C:\ort\src C:\ort\$d a.txt /SEC /IS /NJH /NP /R:0 /W:0"
    RunAs m2 "del C:\ort\$d\copy.txt"
    RunAs m2 "ren C:\ort\$d\f.txt g.txt"
    Write-Host '--- created with a security descriptor passed by the creator'
    RunAs m1 "powershell -NoProfile -ExecutionPolicy Bypass -File C:\ort\work\mk.ps1 C:\ort\$d"
    Show "C:\ort\$d\prot.txt"
    Show "C:\ort\$d\expl.txt"
    RunAs m1 "icacls C:\ort\$d\prot.txt /grant Everyone:R"
    RunAs m1 "icacls C:\ort\$d\expl.txt /grant Everyone:R"
    RunAs m2 "cmd /c `"echo x>>C:\ort\$d\prot.txt`""
    Show "C:\ort\$d\prot.txt"
    Show "C:\ort\$d\expl.txt"
    Write-Host '--- the same creates by the administrator (elevated runner account)'
    & powershell -NoProfile -ExecutionPolicy Bypass -File C:\ort\work\mk.ps1 "C:\ort\$d" adm-
    Write-Host '--- the same creates by m3, a proj member granted WRITE_DAC explicitly'
    RunAs m3 "powershell -NoProfile -ExecutionPolicy Bypass -File C:\ort\work\mk.ps1 C:\ort\$d m3-"
    RunAs m3 "icacls C:\ort\$d\g.txt /grant Everyone:R"
    Write-Host '--- as administrator'
    icacls "C:\ort\$d\g.txt" /grant 'Everyone:R'
    Show "C:\ort\$d\g.txt"
    Get-ChildItem -Recurse "C:\ort\$d" | ForEach-Object { Show $_.FullName }
}
cmd /c ver
