# win-v3.ps1: the Windows Client for NFS against an NFSv3 server, as the
# members m1 (2001), m2 (2002) and out (2003) of proj (3000).  The server
# side made the areas and the files before this runs; this only acts, and
# the server side counts the ACLs afterwards.  Output goes to $Log.
param($Server, $Export, $Log)
$ErrorActionPreference = 'Continue'
Start-Transcript -Path $Log -Force | Out-Null
Get-Date -Format o
whoami
cmd /c ver
$U = "\\$Server\" + ($Export.Trim('/') -replace '/', '\')
"share $U"
Install-WindowsFeature NFS-Client 2>&1 | Out-String
Get-WindowsFeature NFS-Client | Out-String

# Identity mapping by file (Client for NFS reads these when there is no AD).
$etc = "$env:windir\System32\drivers\etc"
Set-Content "$etc\passwd" -Encoding ascii -Value @(
    "m1:x:2001:2000:m1:/home/m1:",
    "m2:x:2002:2000:m2:/home/m2:",
    "out:x:2003:2000:out:/home/out:")
Set-Content "$etc\group" -Encoding ascii -Value @(
    "orusers:x:2000:m1,m2,out",
    "proj:x:3000:m1,m2",
    "solo:x:3001:m1")
nfsadmin client stop 2>&1 | Out-String
nfsadmin client start 2>&1 | Out-String
nfsadmin client 2>&1 | Out-String
nfsfile /? 2>&1 | Out-String

$chars = (48..57) + (65..90) + (97..122)
$plain = (-join ($chars | Get-Random -Count 24 | ForEach-Object { [char]$_ })) + 'aB3!'
$sec = ConvertTo-SecureString $plain -AsPlainText -Force
foreach ($u in 'm1', 'm2', 'out') {
    New-LocalUser -Name $u -Password $sec -PasswordNeverExpires | Out-Null
    Add-LocalGroupMember -Group Users -Member $u
}
New-Item -ItemType Directory -Force C:\w3 | Out-Null
icacls C:\w3 /grant '*S-1-5-32-545:(OI)(CI)F' | Out-Null
$script:n = 0
function RunAs($user, $cmd) {
    $script:n++
    $bat = "C:\w3\t$($script:n).cmd"
    $out = "C:\w3\t$($script:n).txt"
    Set-Content -Path $bat -Encoding ascii -Value "@echo off`r`n$cmd > `"$out`" 2>&1`r`necho rc=%ERRORLEVEL% >> `"$out`""
    $cred = New-Object System.Management.Automation.PSCredential("$env:COMPUTERNAME\$user", $sec)
    "=== [$user] $cmd"
    try {
        Start-Process -FilePath cmd.exe -ArgumentList '/c', $bat -Credential $cred `
            -WorkingDirectory 'C:\w3' -LoadUserProfile -Wait -WindowStyle Hidden
    } catch { "START FAILED: $_" }
    if (Test-Path $out) { Get-Content $out } else { '(no output file)' }
}

"##### how each member is seen"
foreach ($u in 'm1', 'm2', 'out') {
    RunAs $u "mount -o mtype=hard $U X: & mount & net use X: /delete /y"
}
foreach ($a in 'w3or', 'w3stock') {
    $d = "$U\$a"
    "##### $a"
    RunAs m1 "dir $d"
    RunAs m1 "nfsfile /v $d\c1"
    # SETATTR of the mode by the owner and by another member
    RunAs m1 "nfsfile /v /rm=777 $d\c1"
    RunAs m1 "nfsfile /v /rm=600 $d\c2"
    RunAs m2 "nfsfile /v /rm=666 $d\c3"
    RunAs m1 "attrib +r $d\c4"
    RunAs m1 "icacls $d\c5 /grant Everyone:F"
    RunAs m1 "icacls $d\c6 /inheritance:r"
    RunAs m1 "nfsfile /v /rg=3001 $d\c7"
    RunAs m1 "nfsfile /v /ru=2002 $d\c8"
    RunAs m1 "powershell -NoProfile -Command `"(Get-Item $d\c9).LastWriteTime = '2020-01-01'`""
    RunAs m2 "powershell -NoProfile -Command `"(Get-Item $d\c10).LastWriteTime = '2020-01-01'`""
    RunAs m1 "powershell -NoProfile -Command `"`$s=[IO.File]::Open('$d\c11','Open','ReadWrite'); `$s.SetLength(1); `$s.Close()`""
    RunAs m2 "powershell -NoProfile -Command `"`$s=[IO.File]::Open('$d\c12','Open','ReadWrite'); `$s.SetLength(1); `$s.Close()`""
    RunAs out "powershell -NoProfile -Command `"`$s=[IO.File]::Open('$d\c13','Open','ReadWrite'); `$s.SetLength(1); `$s.Close()`""
    # read and write as each
    foreach ($u in 'm1', 'm2', 'out') {
        RunAs $u "type $d\rw"
        RunAs $u "echo $u>>$d\rw"
    }
    # creation: the inherited ACL and the mode the client sends
    RunAs m1 "echo new>$d\new1"
    RunAs m1 "mkdir $d\sub1"
    RunAs m2 "echo s>$d\sub1\s"
    RunAs m1 "nfsfile /v $d\new1"
    RunAs m1 "nfsfile /v $d\sub1"
    RunAs m2 "nfsfile /v /rm=777 $d\new1"
    RunAs m1 "nfsfile /v /rm=777 $d\new1"
    RunAs out "echo x>$d\new2"
}
Get-Date -Format o
"WINV3-DONE"
Stop-Transcript | Out-Null
