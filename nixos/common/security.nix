# Controles de segurança auditáveis: antimalware e atualizações.
# Arquivo separado porque é exatamente o que o pessoal de SI pede evidência —
# dá pra apontar pra ele num relatório em vez de caçar linhas no base.nix.

{ config, pkgs, ... }:

{
  # === Antimalware (equivalente ao XProtect do macOS) ===
  #
  # O XProtect não é um antivírus residente: é assinatura atualizada
  # automaticamente + verificação no momento da execução. A paridade honesta
  # aqui são as DUAS primeiras linhas (updater + varredura agendada). O clamd
  # residente é a mais, e está ligado por dois motivos práticos:
  #   1. numa auditoria, `systemctl is-active clamav-daemon` responder `active`
  #      vale mais que explicar que o antivírus roda on-demand;
  #   2. o scanner agendado do módulo é o `clamdscan`, que FALA com o daemon —
  #      o módulo tem assertion explícita (scanner -> daemon).
  #
  # Custo: o clamd mantém o banco de assinaturas inteiro na RAM (~1,3 GiB). Em
  # fi (15 GiB, com Supabase rodando) isso se nota. Se apertar, desligue
  # daemon+scanner e deixe só o updater, usando `clamscan` on-demand: o
  # relatório de SI continua tendo assinatura atualizada automaticamente.
  services.clamav = {
    daemon.enable = true;

    # freshclam. Padrões do módulo: timer horário, até 12 checagens/dia.
    # É este o equivalente direto ao auto-update das assinaturas do XProtect.
    updater.enable = true;

    scanner = {
      enable = true;
      # O padrão do módulo é DIÁRIO às 04:00 usando até 10 cores. Sobre um
      # /home de 259 GiB isso é hora(s) de CPU todo dia num desktop que
      # frequentemente está em uso ou suspenso. Semanal é o que se pratica em
      # estação de trabalho — e o Persistent abaixo garante que a varredura
      # atrasada rode, em vez de ser silenciosamente perdida.
      interval = "Sun 03:00";
    };
  };

  # Os timers do módulo não são persistentes: se a máquina estiver desligada ou
  # suspensa na hora marcada, a execução é simplesmente PERDIDA (e aí o
  # relatório de SI fica sem evidência de varredura). Persistent faz o systemd
  # rodar no próximo boot o que ficou para trás.
  systemd.timers.clamdscan.timerConfig.Persistent = true;
  systemd.timers.clamav-freshclam.timerConfig.Persistent = true;

  # O clamdscan do módulo roda com `--infected --allmatch`, ou seja: REPORTA e
  # não mexe no arquivo. Intencional — nada de quarentena/remoção automática
  # num /home de trabalho. O achado sai no journal: `journalctl -u clamdscan`.

  # === Atualizações automáticas (equivalente ao Software Update) ===
  #
  # Equivalente NixOS do unattended-upgrades. Ficou desligado até 2026-10-26
  # por falta de espaço, não por escolha: um switch é atômico, então a closure
  # atual e a nova coexistem (~40 GiB cada), o que não cabia nos 98 GiB úteis
  # da raiz — testado em 2026-10-21, encheu o disco e o build falhou. Com o
  # resize dos LVs (raiz em 197 GiB úteis, 128 livres) isso deixou de valer.
  # Ver docs/RESIZE-LV-FI.md.
  system.autoUpgrade = {
    enable = true;
    flake = "/home/cawal/git/cwl-dotfiles#fi";

    # `boot`, não `switch`: a geração nova é construída e vira o padrão no
    # próximo boot, em vez de trocar o sistema por baixo de uma máquina em uso
    # às 3 da manhã. Reverter é escolher a geração anterior no menu de boot.
    operation = "boot";

    # O módulo acrescenta `--upgrade` ao nixos-rebuild quando `channel` é null,
    # e isso é um flag de CANAIS (nix-channel --update) que nada faz com flake —
    # a opção existe justamente para desligá-lo nesse caso. Sem isto o comando
    # semanal carrega um flag inútil, no melhor caso ignorado.
    upgrade = false;

    dates = "Mon 03:00";
    randomizedDelaySec = "45min";

    # Sem isto, uma semana em que a máquina estivesse desligada no horário
    # seria simplesmente perdida.
    persistent = true;

    # Nada de reboot automático numa estação de trabalho: quem reinicia é o
    # operador, e é no reboot que a geração nova entra.
    allowReboot = false;

    # Sem `flags` o timer reconstruiria o lock atual, ou seja, não atualizaria
    # NADA — e aí o `operation = "boot"` acima não teria update nenhum para
    # deixar pronto. Estas flags são o que faz o mecanismo de fato avançar.
    #
    # `--update-input` está deprecado no Nix (2.34.7 aqui, ainda aceita) em
    # favor de `nix flake update <input>`. Se um dia cair, a substituição é um
    # preStart rodando `nix flake update` no repositório.
    #
    # Os DOIS pins são atualizados de propósito. O `nixpkgs` estável move o
    # sistema; o `nixpkgs-unstable` move o firefox (ver common/base.nix), que é
    # o componente de maior exposição da máquina — deixá-lo de fora esvaziaria
    # o sentido de segurança disto. O herdr não se move: está pinado por tag.
    # SEM `--commit-lock-file`, por escolha: o nix atualiza o flake.lock na
    # árvore de trabalho e deixa o bump como diff NÃO commitado, para você
    # revisar e commitar na sua cadência. O build da semana usa o lock novo de
    # todo modo (o nix constrói da árvore suja, avisando que ela está suja).
    #
    # O que se paga por isso: entre o disparo do timer e o seu commit, o
    # sistema instalado não corresponde a nenhum commit. A amarração
    # commit↔sistema volta quando você commita o lock.
    #
    # O ganho é não ter o root rodando `git commit` aqui dentro — o git recusa
    # isso num repositório de outro dono ("detected dubious ownership"), e a
    # exceção que ele abre para `sudo git` depende de SUDO_UID, que não existe
    # num serviço systemd. Isso não livra o *build*, que também abre o repo:
    # para isso há o `safe.directory` logo abaixo.
    flags = [
      "--update-input" "nixpkgs"
      "--update-input" "nixpkgs-unstable"
    ];
  };

  # O nix abre o flake via libgit2, que recusa repositório de outro dono
  # ("not owned by current user", libgit2 error code = 7). Foi assim que o
  # disparo de 2026-11-02 morreu em 0,25 s, sem build nenhum. O teste à mão
  # tinha passado porque o libgit2 aceita SUDO_UID, que o systemd não define.
  # Um serviço de root também não tem HOME, então o ~/.gitconfig do root não
  # adianta. O que vale é o /etc/gitconfig, lido pelo libgit2 do nix e pelo
  # git. A exceção cobre só este caminho e não muda a fronteira de confiança,
  # porque o root já constrói o sistema a partir deste repo.
  programs.git = {
    enable = true;
    config.safe.directory = [ "/home/cawal/git/cwl-dotfiles" ];
  };

  # O nix reescreve o flake.lock rodando como root, e o arquivo novo nasce
  # dele. Sem devolver a posse, o próximo `nix flake update` que VOCÊ rodar
  # falha por permissão — e descobrir isso num momento ruim é pior que uma
  # linha aqui. O `-` faz o systemd ignorar falha (ex.: lock inalterado).
  systemd.services.nixos-upgrade.serviceConfig.ExecStartPost =
    "-${pkgs.coreutils}/bin/chown cawal:users /home/cawal/git/cwl-dotfiles/flake.lock";

  # Build que falha não pode deixar o lock novo para trás. O nix grava o
  # flake.lock atualizado ANTES de construir; se o build quebra, a geração não
  # é instalada, mas o lock quebrado ficava na árvore e o próximo switch manual
  # herdava o erro (2026-11-30: zotero 10 sem cache e web.archive.org fora do
  # ar para o firefox-onecrl). Agora: cópia do lock antes, devolvida em caso de
  # falha. A cópia preserva também um lock que você tenha mexido sem commitar.
  systemd.services.nixos-upgrade.serviceConfig.RuntimeDirectory = "nixos-upgrade";
  systemd.services.nixos-upgrade.serviceConfig.ExecStartPre =
    "${pkgs.coreutils}/bin/cp -p /home/cawal/git/cwl-dotfiles/flake.lock /run/nixos-upgrade/flake.lock";
  systemd.services.nixos-upgrade.serviceConfig.ExecStopPost = toString (pkgs.writeShellScript "nixos-upgrade-restore-lock" ''
    if [ "$SERVICE_RESULT" != success ] && [ -f /run/nixos-upgrade/flake.lock ]; then
      echo "nixos-upgrade: build falhou, devolvendo o flake.lock anterior"
      ${pkgs.coreutils}/bin/cp -p /run/nixos-upgrade/flake.lock /home/cawal/git/cwl-dotfiles/flake.lock
    fi
  '');

  # === Pacotes marcados como inseguros, liberados por decisão ===
  #
  # O nixpkgs recusa avaliar pacote com `knownVulnerabilities`, e isso derruba o
  # autoUpgrade inteiro: o disparo de 2026-11-16 falhou só por causa do
  # qutebrowser. Cada exceção aqui é aceite de risco explícito e vale só para a
  # versão exata: quando o nixpkgs mudar a versão, ela deixa de valer e o build
  # volta a falhar, forçando reavaliar.
  #
  # qutebrowser 3.7.0: "Still accepts eMudhra TLS certs." A CA eMudhra perdeu a
  # confiança dos navegadores e o QtWebEngine ainda a aceita. O risco é um
  # certificado dela, emitido indevidamente, passar por válido no qutebrowser.
  # Os navegadores principais (firefox, zen) não são afetados.
  nixpkgs.config.permittedInsecurePackages = [
    "qutebrowser-3.7.0"
  ];

  # O nix.gc semanal com `--delete-older-than 30d` (ver common/base.nix) deve
  # ser MANTIDO como está, não apertado: atualização não supervisionada é
  # justamente a situação em que se quer uma geração antiga para dar rollback.
  # Guardar histórico é barato — 6 gerações ocupavam 38,8–39,6 GiB num store de
  # 43 GiB (medido em 2026-10-21), porque compartilham quase tudo.

  # Resumo do que está automatizado e é auditável por timer systemd:
  #   - sistema: nixos-upgrade.timer (semanal, geração nova no próximo boot);
  #   - assinaturas de antimalware: clamav-freshclam.timer (horário);
  #   - varredura de antimalware: clamdscan.timer (semanal);
  #   - firmware: fwupd-refresh.timer (ver common/services.nix);
  #   - coleta de lixo do store: nix-gc.timer (ver common/base.nix).
  # A cadência das atualizações de pacote segue versionada em git:
  # `git log -- flake.lock`.
}
