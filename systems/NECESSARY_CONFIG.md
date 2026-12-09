1. System:
    1. ~~nixpkgs-unstable~~
    2. ~~nur~~
    3. ~~NO! home-manager~~
    4. ~~system-scripts input~~
    5. nixos-hardware
        1. hardware.enableRedistributableFirmware?
        2. hardware.cpu.<arch>.updateMicrocode?
    6. ~~nix-monitored input~~
    7. custom lib
        1. ~~NO! tr_oos. custom lib is a nothingburger for now. (actually, YES!)~~
    8. ~~meta module~~
        1. shared
            1. ~~tr.mainuser.homedir~~
            2. ~~tr.mainuser.username~~
            3. ~~tr.configdir~~
        2. nixos
            1. inputs.nixos-hardware.nixosModules.common-hidpi
            2. nix-monitored
            3. experimental features
            4. trusted users
            5. i18n
            6. console.keymap
            7. allowUnfree
            8. curl
            9. mkpasswd
            10. bashInteractive
            11. system-scripts
            12. env vars
            13. nix gc
            14. system.stateVersion
    9. ~~allowUnfree everywhere~~
    10. drivers
        1. maybe clipboard if ssh wl-copy is a thing -> no, put this in ssh via waypipe
        2. ~~kernel~~
        3. ~~network~~
    11. filesystem
        1. hw config
        2. ~~btrfhs~~
        3. ~~boot~~
        4. ~~zfs~~
    12. programs
        1. ~~man~~
        2. ~~neofetch~~
        3. ~~ssh~~
            1. ~~waypipe~~ or maybe clippy
            2. pipewire
            3. input device forwarding? (video, gamepads, etc)
            4. yk maybe no input forwarding, because i would need a desktop. Same goes for waypipe/pipewire
            5. actually, i do need waypipe for git op ssh login
            6. No i dont!
        4. ~~git~~
        5. ~~docker~~
        6. ~~micro~~
        7. ~~nix-index-database~~
        8. ~~cmatrix~~
        9. ~~cowsay~~
        10. ~~findf~~
        11. ~~fuck~~
        12. ~~hollywood~~
        13. ~~mtr~~
        14. ~~rdap~~
    13. ~~users?~~
        1. root
        2. thomas
            1. isNormalUser = true???
            2. groups
                1. wheel
                2. audio
                3. video
                4. pipewire
                5. networkmanager
                6. cdrom
                7. users
                8. plugdev
                9. input
                10. docker
                11. gamemode
                12. wireshark
                13. libvirtd
            3. DO NOT set hashed password
                1. use a secrets manager
            4. set sudo security
    14. host.id
    15. host.name
    16. magic sysreq key?
