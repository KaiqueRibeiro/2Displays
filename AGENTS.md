# 2Displays

Transforma o iMac num monitor estendido do MacBook. O MacBook cria um monitor virtual, captura a imagem dele, codifica e manda pela rede, e o iMac mostra essa imagem em tela cheia, pixel a pixel.

- **Emissor:** MacBook Air M2 (arm64), macOS 27.
- **Receptor:** iMac Retina 4K 21,5" 2017 (x86_64), macOS 26 via OpenCore Legacy Patcher.
- **Conexão:** Wi-Fi 5 GHz da casa agora; ponte Thunderbolt quando o cabo chegar. Nada pode depender do cabo.
- Uso pessoal: sem App Store e sem notarização.
- **Nome:** 2Displays desde a 0.5.1 (até a 0.5.0, TelaExtra, #14).
  - No código Swift, que não aceita nome começando com número, os módulos são `TwoDisplays…`.
  - O certificado de assinatura continua "TelaExtra Dev".

O plano das fases, as decisões e os números medidos estão em [`NOTES.md`](NOTES.md) e em [`docs/roadmap.md`](docs/roadmap.md).

## Stack

- **Linguagem:** Swift 6.4, modo de linguagem 6, alvo mínimo macOS 26.
- **Build:** Swift Package (`Package.swift`), sem Xcode, só com as Command Line Tools.
  - Os `.app` são montados e assinados por `scripts/empacotar` (Fase 1), com o certificado próprio "TelaExtra Dev".
- **Frameworks da Apple:** CoreGraphics (monitor virtual por API privada), ScreenCaptureKit, VideoToolbox, Network.framework, Metal (shaders compilados em tempo de execução), Compression, os.Logger.
- **Dependências externas:** nenhuma.
- **Idiomas:** código e identificadores em inglês; issues, PRs, commits e documentação em pt-BR.

## Pastas

| Pasta | O que tem |
|---|---|
| `Sources/TwoDisplaysKit/` | Comum ao emissor e ao receptor: protocolo, transporte (TCP e TLS com chave pré-compartilhada), codec, sessão de vídeo (`Session/`), pareamento (`Pairing/`), estatísticas, `TestEnvironment`, `Log`. Compila em arm64 e x86_64. |
| `Sources/CGVirtualDisplayPrivate/` | Declarações da API privada do monitor virtual (crédito em `THIRD_PARTY_NOTICES.md`). |
| `Sources/TwoDisplaysSenderCore/`, `Sources/TwoDisplaysReceiverCore/` | O que toca o sistema de cada lado: o monitor virtual e a captura; o Metal, o modo de tela, a tela acesa e o serviço do receptor (`ReceiverService`, testado no loopback). |
| `Sources/SyntheticFrames/` | Quadros sintéticos (texto de código fictício com CoreText) e a captura sintética que os entrega a 60 Hz, para a sonda e os testes. Nunca a tela real. |
| `Sources/2displays-probe/` | CLI das provas de conceito da Fase 0 e das medições. |
| `Sources/TwoDisplaysSender/`, `Sources/TwoDisplaysReceiver/` | Os apps: `2Displays.app` (emissor, arm64) e `2Displays Receptor.app` (receptor, x86_64). |
| `Resources/Sender/`, `Resources/Receiver/` | Os modelos de `Info.plist` dos apps; o `scripts/empacotar` preenche a versão. |
| `testes/unidade/`, `testes/seguranca/`, `testes/e2e/` | Alvos `UnitTests`, `SecurityTests` e `EndToEndTests` (Swift Testing). |
| `testes/apoio/` | Alvo `TestSupport`: os simulados (loopback, receptor de vídeo, link lento) e os dados fictícios. |
| `docs/` | `roadmap.md` e `testes/roteiro.md` (roteiro manual do dono). |

## Comandos

```bash
scripts/verificar           # build arm64 + x86_64, testes de unidade e de segurança
scripts/verificar --e2e     # o mesmo + ponta a ponta (loopback com o VideoToolbox real)
scripts/probe <comando>     # compila e roda o 2displays-probe no MacBook (scripts/probe help)
scripts/imac <comando>      # compila para o iMac (x86_64), envia para ~/2Displays/ e roda lá por ssh imac
scripts/empacotar           # monta os apps em release, assina com "TelaExtra Dev", instala no MacBook e no iMac
scripts/empacotar --check --saida <pasta>   # monta dos builds de debug, assina ad hoc e só confere (os testes usam)
```

- **Versão:** um lugar só, `Sources/TwoDisplaysKit/Version.swift` (`TwoDisplays.version`). A sonda usa essa constante, e o `scripts/empacotar` lê a mesma linha para os `Info.plist`.
- **Assinatura:** só o dono roda o `scripts/empacotar` sem `--check`. Na primeira vez, o macOS pede a senha dele para o `codesign` usar a chave. Dentro dos testes, o script recusa tudo que não for o `--check`.
- **Apps abertos:** o `scripts/empacotar` recusa instalar (código 5) com o emissor aberto no MacBook ou o receptor aberto no iMac. O roteiro pede para fechar os dois antes.
- **Autoteste do receptor:** o MacBook não tem o Rosetta, então o app x86_64 só roda no iMac. O `scripts/empacotar` roda o `--self-test` do receptor lá, depois de instalar.

- **Medição de rede:** `scripts/imac net-listen --once --seconds 400` em segundo plano e, quando ele disser "Escutando", `scripts/probe net-run --json > ~/Library/Caches/2Displays/probe/<nome>.json`. Os números vão para o `NOTES.md`; o JSON fica fora do projeto.
  - **Com TLS:** `--tls` nos dois lados (chave pública de medição, nunca a do pareamento).
  - **Só pelo cabo:** `--via cabo` no `net-run` e no `session-send` (#25). Sem ele, vai pelo que o sistema escolher; o relatório diz a interface.
  - **O Wi-Fi alterna entre trechos calmos e trechos com picos:** compare rodadas feitas uma logo depois da outra, e olhe os picos do ping de cada uma antes de atribuir a diferença a outra coisa.
- **Medição do modo sem perdas:** `scripts/probe lossless-bench` no MacBook e `scripts/imac lossless-bench` no iMac (`--cell`, `--codec`, `--threads`).
- **Medição de codec:**
  1. `scripts/probe encode`: a matriz; os streams ficam em `~/Library/Caches/2Displays/probe/streams`.
  2. `scp -q -r ~/Library/Caches/2Displays/probe/streams imac:2Displays/`.
  3. `scripts/imac decode --dir 2Displays/streams`.
  - **Ao vivo:** `scripts/imac decode --listen --once --seconds 300` em segundo plano e `scripts/probe stream`.
- **Metal do receptor:** `scripts/imac render` (quadros sintéticos) ou `ssh imac 2Displays/2displays-probe render --file 2Displays/streams/<stream>.tlxv`. É fora da tela: nada aparece no iMac.
- **Sessão dos apps entre os dois Macs, sem tocar nas telas:**
  1. `scripts/imac session-listen --once --seconds 120` em segundo plano;
  2. quando ele disser "Escutando", `scripts/probe session-send --json > ~/Library/Caches/2Displays/probe/<nome>.json`.
  - **O modo sem perdas:** `session-send --lossless`, com a conferência pixel a pixel no fim.
  - **Tempos do emissor:** a sonda é build de debug, e os apps são release. Para os tempos de montar os pedaços sem perdas, compile a sonda em release (`swift build -c release --product 2displays-probe --scratch-path ~/Library/Caches/2Displays/build/arm64-release`) e rode o binário de `…/arm64-release/release/`.
- **Sessões reais do app:** o emissor salva o resumo de cada uma, com os números de cada segundo, em `~/Library/Caches/2Displays/sessoes/`.
  - `scripts/probe session-report` analisa o resumo mais recente; com `scripts/probe session-report <arquivo>`, um resumo dado (também os do `session-send --json`).
  - A análise traz o total, o atraso mais frequente segundo a segundo e as travadas. Os números vão para o `NOTES.md`.
  - O dono não precisa anotar números durante a sessão.

- **Build fora da pasta do projeto:** a pasta é sincronizada pelo iCloud. O `verificar` usa `~/Library/Caches/2Displays/build/<arch>` (`--scratch-path`). Para rodar `swift build`/`swift test` à mão, passe o mesmo `--scratch-path`.
- **Build do VS Code:**
  - A extensão Swift compila em `.build`, que é um atalho para `~/Library/Caches/2Displays/build/vscode`.
  - O teste de segurança falha em três casos: se a `.build` voltar a ser uma pasta dentro do projeto, se o atalho apontar para dentro dele ou se estiver quebrado.
  - Para refazer o atalho, tire a `.build` do caminho (mova a pasta para `~/Library/Caches/2Displays/build/vscode`, se ela ainda não existir) e rode `mkdir -p ~/Library/Caches/2Displays/build/vscode` e `ln -s ~/Library/Caches/2Displays/build/vscode .build`.
- **Swift Testing sem Xcode:** o `swift test` precisa de `-Xswiftc -plugin-path -Xswiftc <CLT>/usr/lib/swift/host/plugins/testing`. O `verificar` já passa.
- **iMac:** por SSH, com o apelido `imac` (`ssh imac …`, `scp … imac:…`).

## Testes

- **Unidade e segurança** rodam sempre. Os de segurança incluem as conferências estáticas do repositório:
  - nenhuma chave privada;
  - nenhuma mídia fora de `testes/apoio/fixtures/`;
  - nenhum caminho pessoal absoluto;
  - nenhum segredo em log;
  - nenhuma cópia "nome 2";
  - a `.build` do VS Code fora da sincronização do iCloud.
- **Ponta a ponta:** não há interface web, então o Playwright da base não se aplica. Os testes ponta a ponta são de loopback:
  - quadros sintéticos → VideoToolbox real → TCP em 127.0.0.1 → decodificação → comparação;
  - o CLI e os apps são rodados como processos, com `TWODISPLAYS_TEST=1`.
- **Simulados (`testes/apoio/`):** os testes nunca criam monitor virtual real, não capturam a tela, não anunciam no Bonjour da rede da casa e não tocam o Keychain real.
  - **Pareamento:** usam o `MemoryPairingStore` e o `PairingFixture`, um par fictício com uma chave aleatória criada no teste. O `KeychainPairingStore` recusa rodar dentro dos testes.
  - O código que toca o sistema chama `TestEnvironment.refuseInTests(_:)` primeiro.
  - O `TestEnvironment` reconhece o teste pela variável `TWODISPLAYS_TEST=1` e pelo Swift Testing ou XCTest carregados no processo.
- **Dados fictícios:** os textos e as imagens dos testes são gerados ou inventados. Prints da tela real nunca entram no repositório.
- **Prints de tela:** quando houver tela (overlay, menu, aviso), confira com imagens geradas fora da tela (offscreen) com dados fictícios, salvas no scratchpad da sessão, antes de mandar o roteiro.
  - **Painel de estatísticas do iMac:** `scripts/probe overlay-preview --out <scratchpad>/overlay.png` (e `--empty`, antes do primeiro segundo de números).

## Fluxo de trabalho

- Cada mudança: confira as issues abertas (`gh issue list`) → abra a issue (`gh issue create`) com Objetivo, Ordem, Escopo, Testes e Fora do escopo → espere o OK do dono na issue.
- O OK dado na conversa vira comentário na issue antes da branch. A mudança de escopo durante o trabalho também, com o motivo.
- Depois:
  1. branch `feat/<nº>-…`, `fix/<nº>-…` ou `docs/<nº>-…` a partir da `main` atualizada;
  2. commits `feat:`/`fix:` (código com os testes) e `docs:` (CHANGELOG, roteiro, roadmap, NOTES e versão), com `(#nº)`;
  3. PR com `Closes #<nº>`, O que muda, Testes (com os números) e Para testar;
  4. merge na `main` só depois do OK do dono, com `gh pr merge <nº> --merge --delete-branch`;
  5. `git fetch --prune`;
  6. `scripts/verificar --e2e` na `main`;
  7. tag `vX.Y.Z`.
- A branch da issue sai no merge (no GitHub e na pasta local). Os pontos de restauração são as tags de versão.
- Issue concluída fecha pelo `Closes #<nº>` e fica no repositório para consulta. Nunca apague uma issue.
- **Cada versão:** `MAIOR.MENOR.CORREÇÃO` com o nome da fase, uma seção no `CHANGELOG.md` e o roteiro em `docs/testes/roteiro.md`.
  - **Fase 0:** `0.1.0`–`0.3.0` PoC.
  - **Fase 1:** `0.4+` Alpha.
  - **Fases 2 e 3:** Beta.
  - **Fim da Fase 3:** `1.0.0`.
- O roteiro só vai ao dono depois de o `scripts/verificar --e2e` passar, e tem só o que precisa do dono: olhar a tela do iMac, usar no dia a dia, mexer nos Ajustes do Sistema. O `verificar` não entra: o resultado dele vai no PR.
- O roteiro tem só o que está em aberto: a cada PR, a seção anterior sai e entra a nova (o histórico fica no Git). Um teste antigo só fica se continuar relevante, como o de uma issue ainda aberta.
- Cada rodada do roteiro vira comentário no PR: o que o dono pediu, o que mudou (commits) e os números do `verificar`.
- Rode `scripts/verificar` antes de cada commit, e com `--e2e` quando mexer em rede, codec, captura, interface ou segurança.
- Teste novo para cada comportamento novo. Achado de segurança sem correção entra como teste desabilitado (`.disabled("…")`, com a issue) e sai junto com a correção.
- Conferência que vale repetir vira teste automático.
- Números medidos (vazão, atraso, tempos de codificação e decodificação) vão para o `NOTES.md`, com a data, a conexão e as versões do macOS e do OCLP.
- **Pasta sincronizada pelo iCloud:**
  - nada de dados reais nem segredos dentro dela;
  - antes de cada merge, procure as cópias "nome 2" (`find . -name "* 2*" -not -path "./.git/*" -not -path "./_lixeira/*"`, e também dentro do `.git`: `find .git -name "* 2*"`) e mova-as para `_lixeira/`, numa subpasta por pasta de origem.
- Nunca faça merge, push na `main` ou ação irreversível sem o OK do dono.
- Nunca mude configuração do sistema (Wi-Fi, `awdl0`, firewall, `defaults`, Compartilhamento) em nenhum dos dois Macs sem perguntar: meça e documente.
- Issues, PRs e commits em pt-BR.
