# zotero-mcp (github.com/54yyyu/zotero-mcp): servidor MCP + `zotero-cli` +
# skill `zotero-cli`, para Claude Code e opencode. Revisado em 2026-12-04
# (v0.17.5): sem telemetria, sem hook de instalação, wheel do PyPI idêntico à
# tag. Lê o zotero.sqlite em modo imutável; escreve só pela API do Zotero.
#
# Instalado com `uv tool`, fora do Nix: os extras ([pdf] = pymupdf) são wheels
# manylinux. A versão é PINADA abaixo; para atualizar, troque `version` e
# rode o switch. NÃO use `zotero-mcp update`, que instala @latest por fora.
#
# `--managed-python` é o ajuste que faz as libs C++ serem encontradas. Com o
# python do Nix, o venv herda o loader do Nix, que ignora o nix-ld, e o
# pymupdf/numpy/onnxruntime morrem com "libstdc++.so.6: cannot open shared
# object file". O python do uv (python-build-standalone) usa o loader padrão,
# ou seja, passa pelo nix-ld e recebe as libs de programs.nix-ld.libraries
# (common/base.nix, stdenv.cc.cc.lib = libstdc++).
#
# O caminho padrão é a skill + `zotero-cli` pelo shell: os schemas das
# ferramentas do MCP custam ~13k tokens de contexto em toda requisição, e o
# CLI só custa o que roda. Mesmo assim o MCP fica cadastrado nos dois:
#   - opencode (opencode/opencode.json): "enabled": false, liga pela UI;
#   - Claude Code (claude/mcp-user.json, escopo user): nasce LIGADO em todo
#     diretório. O Claude não tem "desligado" global: `/mcp disable zotero`
#     grava em disabledMcpServers do PROJETO no ~/.claude.json e vale só ali.
#     Para tirar de vez: removê-lo do mcp-user.json e
#     `claude mcp remove -s user zotero` (a activation não remove).
#
# Quando ligado, SEMPRE só leitura (ZOTERO_LOCAL_WRITE=false): com escrita, a
# ferramenta zotero_attach_file aceita qualquer caminho absoluto e sincroniza o
# arquivo com o zotero.org, então um PDF com prompt injection poderia
# exfiltrar ~/.ssh. Para escrever na biblioteca use o `zotero-cli` (é o que a
# skill ensina), que pede confirmação. ZOTERO_NO_CLAUDE=true impede o servidor
# de ler env do config do Claude Desktop.
#
# NÃO rode `zotero-mcp setup` (reescreve o config do Claude Desktop) nem o
# `install-skill` (a skill vem daqui). Pré-requisito no Zotero: Settings →
# Advanced → "Allow other applications on this computer to communicate".
#
# Remover: `uv tool uninstall zotero-mcp-server`, tirar o import em cawal.nix,
# as entradas "zotero" dos dois configs e `claude mcp remove -s user zotero`.
{ lib, pkgs, ... }:

let
  version = "0.17.5";
  spec = "zotero-mcp-server[pdf]==${version}";
  toolDir = "$HOME/.local/share/uv/tools/zotero-mcp-server";
  uv = "${pkgs.uv}/bin/uv";
in
{
  # (Re)instala quando falta, quando a versão difere do pin ou quando o venv
  # usa o python do Nix (instalação manual antiga, sem --managed-python).
  home.activation.installZoteroMcp = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    current="$(${uv} tool list 2>/dev/null | ${pkgs.gnused}/bin/sed -n 's/^zotero-mcp-server v//p')"
    py="$(readlink -f "${toolDir}/bin/python" 2>/dev/null || true)"
    if [ "$current" != "${version}" ] || [ -z "$py" ] || [ "''${py#/nix/store/}" != "$py" ]; then
      echo "zotero-mcp: instalando ${spec} (python do uv)"
      ${uv} tool install --force --managed-python "${spec}" \
        || echo "zotero-mcp: FALHA na instalação (segue o rebuild)"
    fi
  '';

  # Skill no mesmo esquema do skills.nix: ~/.agents/skills/<nome> (lido pelo
  # opencode) e link em ~/.claude/skills. Aponta para a cópia DENTRO do pacote
  # instalado, então acompanha a versão sem passo extra. Uma cópia comum
  # deixada pelo `install-skill` é movida para ~/.local/state/zotero-mcp/ —
  # FORA das pastas de skills: um zotero-cli.backup ao lado era carregado pelo
  # Claude como skill duplicada (visto em 2026-12-04).
  home.activation.zoteroCliSkill = lib.hm.dag.entryAfter [ "installZoteroMcp" ] ''
    src="$(ls -d ${toolDir}/lib/python3*/site-packages/zotero_mcp/skills/zotero-cli 2>/dev/null | head -n1)"
    bak="$HOME/.local/state/zotero-mcp"
    if [ -n "$src" ]; then
      for dest in "$HOME/.agents/skills/zotero-cli" "$HOME/.claude/skills/zotero-cli"; do
        if [ -e "$dest" ] && [ ! -L "$dest" ]; then
          name="skill-backup-$(basename "$(dirname "$(dirname "$dest")")")"
          echo "zotero-mcp: movendo $dest para $bak/$name"
          mkdir -p "$bak"; rm -rf "$bak/$name"; mv "$dest" "$bak/$name"
        fi
      done
      mkdir -p "$HOME/.agents/skills" "$HOME/.claude/skills"
      ln -sfn "$src" "$HOME/.agents/skills/zotero-cli"
      ln -sfn ../../.agents/skills/zotero-cli "$HOME/.claude/skills/zotero-cli"
    else
      echo "zotero-mcp: skill não encontrada no pacote (instalação falhou?)"
    fi
  '';
}
