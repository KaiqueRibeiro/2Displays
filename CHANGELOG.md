# Changelog

Todas as mudanças relevantes do TelaExtra ficam aqui.

O formato segue o [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/). As versões são `MAIOR.MENOR.CORREÇÃO` numéricas, com o nome da fase à parte.

## [0.1.0] · PoC · 2026-11-28

### Adicionado
- Estrutura inicial do projeto:
  - pacote Swift com o módulo comum `TelaExtraKit` (`TestEnvironment`, `Log`);
  - testes de unidade e de segurança, com as conferências estáticas do repositório;
  - o `scripts/verificar`;
  - os documentos do fluxo de trabalho.
- Monitor virtual pela API privada `CGVirtualDisplay` (#1):
  - 4096×2304 pixels, "parece 2048×1152" (HiDPI), 60 Hz, 476×268 mm;
  - as variantes A e B de modos;
  - a remoção garantida ao encerrar, inclusive por Ctrl+C.
- `telaextra-probe display` com `--check` (JSON com modos, escala e cor), `--seconds`, `--variant` e `--dry-run`.
- `scripts/probe`, que compila e roda a sonda, e `scripts/comum.sh`, com as variáveis comuns dos scripts.
- Testes ponta a ponta que rodam o CLI como processo, sem criar monitor.
- Permissões do agente no `.claude/settings.json`.

### Corrigido
- A `.build` da extensão Swift do VS Code saiu da sincronização do iCloud: agora é um atalho para `~/Library/Caches/TelaExtra/build/vscode`. Um teste de segurança confere o atalho.
