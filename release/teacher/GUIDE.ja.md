# メンバーがグループから取り上げられない ZFS のグループ共有ディレクトリ

この手引きは zakinko/netbsd-zfs のリリース teacher-2026-12-22.2 に付けるものです。
インストールの方法、グループ共有ディレクトリを一歩ずつ作る方法、日々の使い方と
確かめ方、ソースからの構築方法を書いています。

下のコマンドはすべて、このリリースからインストールしたシステムで、書いてある順に
実行しました。各コマンドの下に載せているのは、そのとき実際に出た出力です。
プロンプトでは NetBSD のシステムを `netbsd`、Linux の NFS クライアントを `client`
と呼んでいます。

## 1. 何をするものか、二つのやり方

問題: ディレクトリがグループのもので、その中のファイルへのグループのアクセスは
グループの ACL エントリで与えています。メンバーがファイルを作るとそのメンバーが
所有者になり、今の ZFS では所有者はいつでもファイルのモードと ACL を変えられます。
そのためメンバーが `chmod 600 file` や `setfacl -b file` を実行すると、ディレクトリの
ACL が読めると言っていても、グループの他の人はそのファイルを読めなくなります。

このリリースには、それを止めるやり方が二つあります。どちらもサーバ上でも
NFSv4.1 越しでも同じように働きます。

**OWNER_RIGHTS@** (draft-ietf-nfsv4-acls-update-06、8.4.3)。`owner_rights@` という
ACL エントリは、ファイルの所有者に何を許すかを言います。所有者が暗黙に持っている
ACL とモードを変える権利は、これで置き換わります。ディレクトリに `read_acl`
だけを許す継承付きの `owner_rights@` エントリを付けておくと、中に作る新しい
ファイルにもすべてそのエントリが付きます。すると所有者の `chmod` と `setfacl` は
"Operation not permitted" で断られ、ファイルにはグループのエントリが残ります。
ファイルはそれぞれの ACL を持つ普通の ZFS のファイルとして扱い、所有者の力だけを
制限したいときに使います。

**aclscope=directory** (ZFS の property)。この property を付けたファイルシステム
では、AFS と同じく ACL を持つのはディレクトリだけです。ファイルへのアクセスは、
そのファイルがあるディレクトリの ACL で決まります。ファイル自身の ACL は見ないので、
所有者が消せるものはファイルにはありません。所有者は `chmod` を実行できますが、
モードは AFS と同じ形でだけ効きます。所有者の rwx のビットが全員に効くのです。
`chmod 600` や `chmod 777` はグループには何も変えませんが、`chmod 000` はグループ
全体からも読み書きを取り上げます。所有者 (か root) がビットを戻すまでそのままです。
ACL はこれでは変わりません。ディレクトリの中のファイルを全部同じに扱い、一か所で
管理したいときに使います。

まとめると、OWNER_RIGHTS@ ではメンバーは何も変えられません。aclscope=directory
ではメンバーにできるのは、`chmod 000` でファイルを全員 (自分も含めて) から読めなく
することだけです。

## 2. インストール

形は二つあります。

- `NetBSD-11.99.10-amd64.iso`: インストール CD。ルートファイルシステムを ZFS の
  pool に置いて NetBSD をインストールします。
- `netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz`: インストール済みの
  NetBSD 11.0/amd64 に重ねる kernel、module、ZFS。

どちらも同じ kernel (NFSv4.1 サーバ入りの NetBSD-current 11.99.10) と同じ ZFS
(OWNER_RIGHTS@ と aclscope 入りの OpenZFS) です。開発中のものなので、入れ直せる
機械か VM で使ってください。

まず、ダウンロードしたファイルを `SHA256` と照らし合わせます。Linux では

<!-- run: client -->
```sh
cd /var/tmp/dl && sha256sum -c --ignore-missing SHA256
```

NetBSD では目で比べます。

<!-- run: tgz -->
```sh
cd /root/dl && sha256 netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz
cd /root/dl && grep tar.gz SHA256
```

### 2.1 ISO

amd64 の機械か VM なら何でもかまいません。qemu なら、例えばシステム用に 16 GB、
3 章のデータ用 pool に 4 GB の二つ目のディスクを用意して

<!-- run: client -->
```sh
cd /var/tmp/vm && qemu-img create -f raw netbsd.img 16G
cd /var/tmp/vm && qemu-img create -f raw data.img 4G
cd /var/tmp/vm && qemu-system-x86_64 -accel kvm -m 2048 -smp 2 -drive file=netbsd.img,format=raw -drive file=data.img,format=raw -cdrom /var/tmp/dl/NetBSD-11.99.10-amd64.iso -boot d -display none -vnc 127.0.0.1:1 -daemonize
```

VNC viewer で display 1 につなぎます。CD はいつもどおり sysinst で起動します。
質問には普通のインストールと同じように答え、パーティションのところだけ次のように
します。

1. "On which disk do you want to install NetBSD?": 一つ目のディスク (ここでは
   `wd0`)。
2. "Please select a partitioning scheme": "Guid Partition Table (GPT)"。
3. "What would you like to do?": **"c: Use default partition sizes, root on ZFS"**
   を選びます。sysinst は次のように表示します。

        Flags: (I)nstall, (N)ewfs, (B)ootable.  Total size: 8192M, free: 31K
             Start (MB)     End (MB)    Size (MB)  FS type Flag Filesystem
           ------------ ------------ ------------ -------- ---- ----------------
        a:            0          255          256 Boot par N    /altroot
        b:          256         6142         5887      ZFS IN   /
        c:         6143         8190         2048     swap

   (これは 8 GB のディスクのときのものです)。小さな FFS のパーティションに
   kernel、zfs module、ルートの ramdisk が入り、boot loader はそこからシステムを
   起動します。boot loader 自身は ZFS を読みません。"Partition sizes ok" を
   選びます。
4. "Shall we continue?" の後、sysinst は

        /sbin/zpool create -f -m none -o cachefile=none rpool /dev/dk0
        /sbin/zfs create -o mountpoint=legacy rpool/ROOT
        /sbin/zpool set bootfs=rpool/ROOT rpool

   と boot パーティションの newfs を実行します。残り (bootblocks、sets、root の
   パスワード、ネットワーク) はいつもどおりです。sets は全部入れてください。

再起動するとルートは `rpool/ROOT` です。

<!-- run: server -->
```sh
uname -r
mount | grep ' on / '
zpool list rpool
zpool get feature@acl_owner_rights rpool
```

### 2.2 NetBSD 11.0 に tar.gz を重ねる

インストール済みの NetBSD 11.0/amd64 で、root で、ダウンロードしたファイルの
あるディレクトリ (ここでは `/root/dl`。root だけが書ける所にして、展開してから
インストールするまでの間に他の人がファイルを変えられないようにします) で

<!-- run: tgz -->
```sh
uname -r
cd /root/dl && tar -xzf netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz
sh /root/dl/netbsd-zfs-acl-11.99.10-for-11.0-amd64/install.sh
shutdown -r now
uname -r
ls -l /netbsd /netbsd.old
```

install.sh は /netbsd、/stand/amd64/11.99.10/modules の下の module、base の同名の
ものに代わる OpenZFS のコマンドとライブラリ、`owner_rights@` を知っている setfacl
と getfacl、nfsv4d とその rc.d スクリプトを入れます。その前に、置き換える
ファイルを kernel も含めて全部 /var/backups/netbsd-zfs-acl/replaced.tar
に取っておきます (もう一度実行すると replaced.2.tar などに増えます。二回目でも
一回目の控えはそのまま残ります)。置き換えたファイルと足したファイルの一覧も同じ
所に置きます。/ が ZFS にあるとき、root 以外のユーザーが展開したファイルのとき、
/ の空きがファイルの大きさの二倍に満たないときは、実行を断ります。元の kernel は
/netbsd.old にも残すので、新しい kernel が立ち上がらないときは boot のプロンプトで
`boot netbsd.old` として起動できます。install.sh が途中で止まると、古い kernel の
まま ZFS のコマンドだけ新しくなっていることがあり、古い zfs module とは話が
通じません。もう一度実行して終わらせてください。

素の 11.0 に戻すには

<!-- run: tgz -->
```sh
for t in /var/backups/netbsd-zfs-acl/replaced*.tar; do tar -C / -xpf "$t"; done
shutdown -r now
uname -r
```

何も置き換えずに足したファイルは残ります。一覧は
/var/backups/netbsd-zfs-acl/added.list にあり、
`cd / && xargs rm -f < /var/backups/netbsd-zfs-acl/added.list` で消せます。
/etc/defaults/rc.conf に足した `nfsv4d=NO` の行も残りますが、11.0 では何もしません。
新しい ZFS の feature で作った pool や upgrade した pool (zpool create は全部の
feature を有効にします) は、11.0 の ZFS では import できません。残しておきたい
pool は `-d` と要る feature だけで作るか、このリリースのまま使ってください。

## 3. グループ共有ディレクトリを作る

ここからは、ISO からインストールしたシステムで実行します。tar.gz のシステムでも
同じです。例のグループは `proj` で、メンバーは alice と bob、carol はメンバーでは
ありません。

### 3.1 データ用の pool

二つ目のディスクは `wd1` です。そこに `tank` という pool を作ります。

<!-- run: server -->
```sh
zpool create tank wd1
zpool status tank
zpool get feature@acl_owner_rights tank
```

`owner_rights@` のエントリを受け付けるには、`acl_owner_rights` が `enabled`
(一度使えば `active`) でなければなりません。このリリースで作った pool には
付いています。古い pool には `zpool set feature@acl_owner_rights=enabled POOL`
で付けます。

### 3.2 グループとユーザー

ここでの NFSv4 はユーザーとグループを番号で運ぶ (AUTH_SYS) ので、サーバでも
すべてのクライアントでも同じ番号にします。

<!-- run: server -->
```sh
groupadd -g 3000 proj
useradd -u 2001 -g users -G proj -s /bin/sh -m alice
useradd -u 2002 -g users -G proj -s /bin/sh -m bob
useradd -u 2003 -g users -s /bin/sh -m carol
id alice
id carol
```

### 3.3 OWNER_RIGHTS@ で

そのためのファイルシステムを作ります。`aclmode=passthrough` は chmod が ACL を
書き換えないようにし、`aclinherit=passthrough` は新しいファイルがディレクトリの
継承エントリをそのまま受け取るようにします。

<!-- run: server -->
```sh
zfs create -o aclmode=passthrough -o aclinherit=passthrough tank/shared
zfs get aclmode,aclinherit,aclscope tank/shared
mkdir /tank/shared/proj
chown root:proj /tank/shared/proj
chmod 770 /tank/shared/proj
setfacl -m owner_rights@:c:fd:allow,g:proj:rwxpDdaARWcs:fd:allow /tank/shared/proj
getfacl /tank/shared/proj
```

エントリは `who:permissions:flags:type` の形です。権限の文字は

    r read_data      w write_data     x execute        p append_data
    D delete_child   d delete         a read_attributes
    A write_attributes                R read_xattr     W write_xattr
    c read_acl       C write_acl      o write_owner    s synchronize

フラグは `f` file_inherit、`d` dir_inherit、`i` inherit_only、`n` no_propagate、
`I` inherited (ファイルがディレクトリから受け取ったエントリにシステムが付ける)
です。つまり

- `owner_rights@:c:fd:allow`: ここに作るファイルやディレクトリの所有者は、所有者
  であることによっては ACL を読むこと (`c`) しかできません。ファイル (`f`) にも
  ディレクトリ (`d`) にも継承されます。
- `g:proj:rwxpDdaARWcs:fd:allow`: グループは読み、書き、実行、追記、削除、属性と
  拡張属性の読み書きができます。`C` (write_acl) と `o` (write_owner) は無いので、
  どのメンバーも ACL を変えたりファイルを人に渡したりできません。

残りの三行は、どの ZFS のファイルもモードから持っている行です。

alice がファイルを作り、グループから取り上げようとしてみます。

<!-- run: server -->
```sh
su alice -c 'echo hello > /tank/shared/proj/report.txt'
getfacl /tank/shared/proj/report.txt
su alice -c 'chmod 600 /tank/shared/proj/report.txt'
su alice -c 'setfacl -b /tank/shared/proj/report.txt'
su alice -c 'setfacl -a 0 g:proj:r::deny /tank/shared/proj/report.txt'
su bob -c 'cat /tank/shared/proj/report.txt'
su bob -c 'echo from bob >> /tank/shared/proj/report.txt'
su carol -c 'cat /tank/shared/proj/report.txt'
```

ファイルはディレクトリから二つのエントリを受け取っています (フラグ `I`)。alice の
試みはどれも断られ、bob は読み書きでき、carol は読めません。

### 3.4 aclscope=directory で

<!-- run: server -->
```sh
zfs create -o aclinherit=passthrough -o aclscope=directory tank/afs
zfs get aclscope tank/afs
mkdir /tank/afs/proj
chown root:proj /tank/afs/proj
chmod 0700 /tank/afs/proj
setfacl -b /tank/afs/proj
setfacl -a 0 g:proj:rwpdaARWcs:fdi:allow /tank/afs/proj
setfacl -a 0 g:proj:rwxpDaRcs:d:allow /tank/afs/proj
getfacl /tank/afs/proj
```

ここで効くのはディレクトリの ACL だけなので、中のファイルに対してグループが何を
できるかと、ディレクトリそのものに対して何をできるかの両方をそこに書きます。

- `g:proj:rwpdaARWcs:fdi:allow`: ファイルに対して (継承専用の `i` なのでディレク
  トリ自身には効きません): 読み、書き、追記、削除、属性。
- `g:proj:rwxpDaRcs:d:allow`: ディレクトリに対して: 一覧 (`r`)、入る (`x`)、
  ファイルを作る (`w`)、サブディレクトリを作る (`p`)、エントリを消す (`D`)。

<!-- run: server -->
```sh
su alice -c 'echo hello > /tank/afs/proj/report.txt'
getfacl /tank/afs/proj/report.txt
su alice -c 'chmod 600 /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
su alice -c 'setfacl -b /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
su carol -c 'cat /tank/afs/proj/report.txt'
su alice -c 'chmod 000 /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
su alice -c 'chmod 644 /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
```

ファイルにはディレクトリのファイル向けのエントリが見えます。alice の `chmod 600`
は通りますが、bob には何も変わりません。`setfacl` は断られます。`chmod 000` は
1 章のとおり bob を締め出し、alice がビットを戻すまでそのままです。

### 3.5 NFSv4 サーバ

export とサービスです。nfsv4d がこのリリースの NFSv4 サーバで、`nfsv4` module を
読み込み、port 2049 で接続を受けます。base の `nfs_server` は一緒に有効にしないで
ください。

この export は AUTH_SYS を使います。クライアントが自分の uid を名乗り、サーバは
それを信じます。port 2049 に送れる人は誰でも alice を名乗れます。この手引きの
クライアントは ssh のトンネルで来るので、127.0.0.1 の特権でない port から届きます。
そのため export は 127.0.0.1 だけを受け付け、`-noresvport` でトンネルを通します。
これはサーバのローカルユーザー全員も、root 以外の誰としてでも通すことになります
(root は対応付けません)。実際のネットワークでは `-noresvport` を外し、クライアントの
サブネットを `-network` と `-mask` で付け、port 2049 はファイアウォールの内側に
置いてください。`setuid=off` は、NFS 越しに作られた set-id のファイルがサーバで
動かないようにします。

<!-- run: server -->
```sh
zfs set setuid=off tank
printf '%s\n' '/tank/shared -noresvport -network 127.0.0.1 -mask 255.255.255.255' '/tank/afs -noresvport -network 127.0.0.1 -mask 255.255.255.255' >> /etc/exports
cat /etc/exports
printf '%s\n' rpcbind=YES mountd=YES nfsv4d=YES >> /etc/rc.conf
/etc/rc.d/rpcbind start
/etc/rc.d/mountd start
/etc/rc.d/nfsv4d start
modstat nfsv4
netstat -an -f inet | grep '\.2049 '
```

/etc/rc.conf にこの行があれば、三つとも起動時に立ち上がります。tar.gz のシステム
では `zfs=YES` も足してください。無いと起動時に pool が import・mount されません
(ISO のインストーラは設定します)。

### 3.6 Linux のクライアント

クライアント (ここでは Ubuntu 24.04、`nfs-common` と `nfs4-acl-tools` を入れたもの)
で、同じユーザーと番号を作り、NFSv4 では番号をそのまま使うようにします。

<!-- run: client -->
```sh
groupadd -g 3000 proj
useradd -u 2001 -g 100 -G proj -m alice
useradd -u 2002 -g 100 -G proj -m bob
useradd -u 2003 -g 100 -m carol
modprobe nfsv4
echo Y > /sys/module/nfs/parameters/nfs4_disable_idmapping
mkdir -p /mnt/shared /mnt/afs
mount -t nfs -o vers=4.1,proto=tcp,port=2049,addr=127.0.0.1,clientaddr=127.0.0.1,sec=sys 127.0.0.1:/tank/shared /mnt/shared
mount -t nfs -o vers=4.1,proto=tcp,port=2049,addr=127.0.0.1,clientaddr=127.0.0.1,sec=sys 127.0.0.1:/tank/afs /mnt/afs
mount -t nfs4
```

ここではサーバの port 2049 をクライアントの 127.0.0.1 に転送しています。ネット
ワーク越しなら `SERVER:/tank/shared` を mount し、`addr` と `clientaddr` は
要りません。

クライアントから同じことを試します。export は root を対応付けないので、クライアントの
root はサーバでは nobody になり、グループのディレクトリには入れません。ACL は
メンバーとして見ます。

<!-- run: client -->
```sh
sudo -u alice sh -c 'echo from the client > /mnt/shared/proj/client.txt'
sudo -u alice nfs4_getfacl /mnt/shared/proj/client.txt
sudo -u alice chmod 600 /mnt/shared/proj/client.txt
sudo -u alice nfs4_setfacl -s A::OWNER@:rwatTnNcCy /mnt/shared/proj/client.txt
sudo -u bob cat /mnt/shared/proj/client.txt
sudo -u carol cat /mnt/shared/proj/client.txt
sudo -u alice sh -c 'echo from the client > /mnt/afs/proj/client.txt'
sudo -u alice chmod 600 /mnt/afs/proj/client.txt
sudo -u bob cat /mnt/afs/proj/client.txt
```

## 4. 日々の使い方

### 4.1 メンバー

新しいメンバーは、`proj` をグループに含むユーザーです。

<!-- run: server -->
```sh
useradd -u 2004 -g users -G proj -s /bin/sh -m dave
su dave -c 'cat /tank/shared/proj/report.txt'
```

誰かをグループから外すには、/etc/group のそのグループの行から名前を消します
(NetBSD の `usermod -G` はグループを足すもので、置き換えはしません)。vigr を使うか、
次のようにします。

<!-- run: server -->
```sh
grep '^proj:' /etc/group
awk -F: -v OFS=: '$1 == "proj" { n = split($4, m, ","); $4 = ""; for (i = 1; i <= n; i++) if (m[i] != "dave") $4 = $4 ($4 == "" ? "" : ",") m[i] } 1' /etc/group > /etc/group.new && mv /etc/group.new /etc/group
grep '^proj:' /etc/group
id dave
su dave -c 'cat /tank/shared/proj/report.txt'
```

(NFS のクライアントはユーザーのグループを自分で持っているので、そちらでも
変えてください。)

### 4.2 ACL を見る

<!-- run: server -->
```sh
getfacl /tank/shared/proj
getfacl -q /tank/shared/proj/report.txt
ls -l /tank/shared/proj
```

`ls -l` でモードの後ろに付く `+` は、ファイルがモード以上の ACL を持っている
しるしです。

### 4.3 共有ディレクトリをもう一つ

ディレクトリごとに、3.3 か 3.4 と同じように、それぞれのグループで設定します。

<!-- run: server -->
```sh
groupadd -g 3001 sales
mkdir /tank/shared/sales
chown root:sales /tank/shared/sales
chmod 770 /tank/shared/sales
setfacl -m owner_rights@:c:fd:allow,g:sales:rwxpDdaARWcs:fd:allow /tank/shared/sales
getfacl -q /tank/shared/sales
```

### 4.4 スナップショット

スナップショットはファイルと一緒に ACL も保ちます。

<!-- run: server -->
```sh
zfs snapshot tank/shared@monday
zfs list -t snapshot
ls /tank/shared/.zfs/snapshot/monday/proj
getfacl -q /tank/shared/.zfs/snapshot/monday/proj/report.txt
```

### 4.5 まとめて試す

`scene-server.sh` と `scene-local.sh` は、tar.gz を展開したディレクトリと、リポ
ジトリの ci/teacher にあります。ISO には入っていません。先にサーバの /var/tmp に
写してください。これらは rpool (無ければ最初の pool) に /scene に mount する
dataset `scene` を作り、OWNER_RIGHTS@ の場所、aclscope=directory の場所、比べる
ための何もしない場所の三つを用意します。ユーザー m1、m2、out (uid 2901-2903) と
グループ scnproj (gid 3900) を足し、/etc/exports に /scene/* の行が無ければ足し、
mountd と nfsv4d を起動します。pool が一つも無いときは、1 GB のファイル
/var/db/scene-pool.img に `scene` という pool を作ります。そのうえで、メンバーがファイルからグループを締め出す八通りのやり方を試します。

<!-- run: server -->
```sh
sh /var/tmp/scene-server.sh > /var/tmp/scene-server.log 2>&1; tail -1 /var/tmp/scene-server.log
sh /var/tmp/scene-local.sh | grep -E '^(PASS|BROKEN)'
```

PASS は、グループがまだ読み書きでき、外の人は読めなかったことを言います。何も
していない場所では `setfacl -b` と deny のエントリで壊れます。これがこのリリースの
扱う問題です。

### 4.6 うまく動かないとき

<!-- run: server -->
```sh
modstat zfs
modstat nfsv4
zfs get aclmode,aclinherit,aclscope tank/shared tank/afs
tail -3 /var/log/nfsv4d.log
rpcinfo -p | grep -E 'mountd|nfs'
```

- `owner_rights@` のエントリで `setfacl: ... Invalid argument`: pool の
  `feature@acl_owner_rights` が有効になっていません (3.1)。
- メンバーがまだモードを変えられる: ディレクトリの `owner_rights@` のエントリが
  無いか `fd` のフラグが無い、またはファイルがそれを付ける前に作られた (継承するのは
  新しいファイルだけです。古いファイルには `setfacl -m` で付けます)。
- クライアントで全部が `nobody` のものになる: `nfs4_disable_idmapping` が `Y`
  でないか、サーバとクライアントで番号が違います。
- mount が止まる: nfsv4d が listen していない (上の `netstat`) か、`nfsv4` module
  が読み込まれていません (`modstat nfsv4`)。

## 5. ソースから構築する

機械を二台使います。NetBSD 11.0/amd64 の一台で OpenZFS のコマンドとライブラリを
作り、Linux の一台 (ここでは Ubuntu 24.04) で build.sh による NetBSD の cross
build、ZFS の kernel module、sets、ISO、tar.gz を作ります。スクリプトはこの
リポジトリ (zakinko/netbsd-zfs、branch teacher-media) にあります。ソースは

- NetBSD: zakinko/NetBSD-src の commit c5d16eed399a36db3fd40760fae11f171ad755f9 (branch nfsv41-aclscope-v1)
  に、ci/teacher/patches の当て物を名前の順に当てたもの。root on ZFS の
  インストーラ (03-05)、modules の set list に nfsv4 (06)、kern/60104 の vnd と
  cgd の直し (07、08)、libc が ZFS のモード由来の ACL を trivial と見る直し (09)、
  device への aio を kernel のバッファ経由にする直し (10)、nfsv4d が accept の
  失敗で止まらない直し (11)。
- ZFS: zakinko/zfs の commit e832f511a02b016c7c1c097bc0e087eb751e169a (branch bsd-aclscope-v5) に
  ci/teacher/zfs-patches を当てたもの。試験の Makefile の直し (01) と、
  スナップショットの mount で ACL の property を読む直し (02)。

### 5.1 NetBSD 11.0 で

<!-- run: build-netbsd -->
```sh
pkg_add autoconf automake libtool-base gmake gettext-tools git-base
git clone -b teacher-media https://github.com/zakinko/netbsd-zfs.git
cd netbsd-zfs && git init -q openzfs && git -C openzfs fetch -q --depth 1 https://github.com/zakinko/zfs.git "$(cat ci/teacher/OPENZFS_REV)" && git -C openzfs checkout -q FETCH_HEAD
cd netbsd-zfs && for p in ci/teacher/zfs-patches/*.patch; do git -C openzfs apply "$PWD/$p"; done
cd netbsd-zfs && NO_AIO=1 sh ci/build-openzfs-user.sh openzfs openzfs-user
cd netbsd-zfs && git init -q nbs && git -C nbs fetch -q --depth 1 https://github.com/zakinko/NetBSD-src.git "$(cat ci/teacher/NBSRC_REV)" && git -C nbs checkout -q FETCH_HEAD
cd netbsd-zfs && sh ci/teacher/build-tools.sh nbs tools
cd netbsd-zfs && tar -cf user.tar openzfs-user/root openzfs-user/static tools
```

`NO_AIO=1` は、zpool がディスクのラベルを lio_listio ではなく pread で読むように
します。6 章を見てください。`netbsd-zfs/user.tar` を Linux の機械に写します。

### 5.2 Linux で

<!-- run: build-linux -->
```sh
sudo apt-get update -q
sudo apt-get install -y -q build-essential zlib1g-dev libarchive-tools
git clone -b teacher-media https://github.com/zakinko/netbsd-zfs.git
cd netbsd-zfs && mkdir -p nbsrc && git init -q nbsrc/src && git -C nbsrc/src fetch -q --depth 1 https://github.com/zakinko/NetBSD-src.git "$(cat ci/teacher/NBSRC_REV)" && git -C nbsrc/src checkout -q FETCH_HEAD
cd netbsd-zfs && tar -xf ../user.tar
cd netbsd-zfs && mkdir -p nbsrc/src/distrib/common/openzfs && cp openzfs-user/static/zpool openzfs-user/static/mount_zfs nbsrc/src/distrib/common/openzfs/
cd netbsd-zfs && PATCHES=$PWD/ci/teacher/patches sh ci/build-iso.sh release
cd netbsd-zfs && git init -q openzfs && git -C openzfs fetch -q --depth 1 https://github.com/zakinko/zfs.git "$(cat ci/teacher/OPENZFS_REV)" && git -C openzfs checkout -q FETCH_HEAD
cd netbsd-zfs && for p in ci/teacher/zfs-patches/*.patch; do git -C openzfs apply "$PWD/$p"; done
cd netbsd-zfs && sh ci/teacher/kmod-trunk.sh openzfs && sh ci/build-openzfs-kmod.sh openzfs
cd netbsd-zfs && sh ci/openzfs-sets.sh openzfs-user nbsrc/openzfs-kmod/zfs.kmod && sh ci/teacher/extra-sets.sh tools
cd netbsd-zfs && sh ci/teacher/cd-runtime.sh openzfs-user nbsrc/openzfs-kmod/zfs.kmod
cd netbsd-zfs && PATCHES=$PWD/ci/teacher/patches sh ci/build-iso.sh iso-image
cd netbsd-zfs && mkdir -p dist && cp nbsrc/rel/images/NetBSD-11.99.10-amd64.iso dist/ && sh ci/teacher/make-overlay.sh openzfs-user tools "$PWD/dist/netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz"
cd netbsd-zfs/dist && sha256sum *
```

ISO と tar.gz は `netbsd-zfs/dist` にできます。ここで使った機械では、NetBSD 側 (4 CPU、8 GB の VM) が
約 6 分、Linux 側 (4 CPU、16 GB) が約 1 時間 45 分かかりました。ほとんどは最初の build.sh です。

## 6. 既知の制限

- kernel はリリースではなく NetBSD-current です。tar.gz はこの kernel を 11.0 の
  userland で動かします。
- tar.gz では、ZFS のファイルを NFSv4 ACL の無いファイルシステム (FFS、tmpfs) へ
  `cp -p` すると "failed to set acl entries ... Operation not supported" で失敗
  します。11.0 の libc が、ZFS がモードから作る ACL を trivial と見ないためです。
  ISO の libc には直し (patch 09) が入っています。
- OpenZFS のコマンドは aio を使わないように作っています (NO_AIO=1)。kernel には
  device への aio の直し (patch 10) が入っているので、これは二重の備えです。
- .zfs/snapshot の下に既に mount されているスナップショットは、mount した時の
  dataset の aclscope のままです。aclscope を変えたら、dataset を unmount して
  mount し直してください。スナップショットも一緒に unmount されます。
- ここでの NFSv4 は AUTH_SYS と番号の id だけです。
- boot loader は ZFS を読みません。kernel と zfs module は FFS の boot
  パーティションから読みます。

teacher-2026-12-22.1 からの変更:

- インストーラが OpenZFS 自身を使うようになり、作る pool に全部の feature
  (`acl_owner_rights` を含む) が付きます (.1 では手で有効にする必要がありました)。
- ディスクでの `zpool create` と `zpool import` で kernel が panic しなくなりました。
  .1 では panic しました。NetBSD-current の aio(4) が kernel thread から呼び出し元の
  メモリを device の read に渡し、DIAGNOSTIC の kernel がそこで止まるためです。
  どのユーザーでも /dev/zero への aio_read(2) で起こせました。kernel は自分の
  バッファ経由で写すようになりました (patch 10)。
- クライアントが accept の前に接続を reset しても nfsv4d が終了しなくなり、
  再起動もできるようになりました (patch 11)。
- aclscope=directory の dataset のスナップショットも、生きている dataset と同じく
  ディレクトリの ACL で判定します。.1 では .zfs/snapshot の中でファイル自身の ACL が
  決めていました。
- install.sh は、二回実行しても一回目の控えを残し、root の持ち物でないファイルを
  断り、空きを確かめます。戻す手順のループは控えを全部読みます。
- ISO のシステムで、ZFS から他のファイルシステムへの `cp -p` が通ります。
- 試験で、pool の `acl_owner_rights` を使った後に、インストールしたシステムを
  pool から再起動しています。
