@AGENTS.md

## Comandos e permissões

- O modo de trabalho é o Auto Mode. Merge, push na `main`, push de tags, `gh repo edit` e `tccutil` pedem confirmação (regras `ask` do `.claude/settings.json`): é o segundo OK do dono.
- Você não edita `.claude/`; a configuração nega essa edição. Mudança de permissão é pedida ao dono, que edita o arquivo.
- Você não lê segredos:
  - nem a chave de pareamento, que o app guarda no Keychain;
  - nem o comando `security`;
  - nem a pasta `~/.ssh`.
  O app guarda e lê a chave em tempo de execução, e o `ssh` usa a chave sozinho.
- Você não usa `sudo` e não muda configuração do sistema em nenhum dos dois Macs (Wi-Fi, `awdl0`, firewall, `defaults write`, Compartilhamento). Para isso, pergunte e passe o comando para o dono rodar.
- iMac: use `ssh imac <comando>` e `scp <arquivo> imac:<destino>`. O binário para o iMac é o do build x86_64 (`~/Library/Caches/2Displays/build/x86_64`). No iMac, os arquivos do projeto ficam em `~/2Displays/`.
- Trabalhe dentro da pasta do projeto. Leia, busque e edite com as ferramentas próprias (ler, buscar, editar, escrever), não com `cat`, `sed`, `grep` ou scripts no terminal.
- Um comando simples por chamada, que case com as regras `allow`, sem prefixo de variável (`X=…;`) nem `cd` no começo. Num comando com `&&`, cada parte precisa estar liberada.
- Arquivos temporários no scratchpad da sessão. Os streams de teste e as saídas das sondas vão para `~/Library/Caches/2Displays/`, nunca para a pasta do projeto.
- Para isolar o trabalho enquanto o dono testa, pergunte antes, em vez de criar uma cópia da pasta fora do projeto.
- O monitor virtual muda o arranjo de telas do MacBook enquanto existe. Rode a sonda que o cria só com o tempo limitado (`--seconds`) e avise o dono antes.
