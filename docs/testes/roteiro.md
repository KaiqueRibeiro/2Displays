# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.5.0 · Alpha · O vídeo do monitor virtual no iMac (#9) · nos dois Macs

### O que a automação já conferiu
- O caminho inteiro, com quadros sintéticos no lugar da tela:
  - captura → HEVC → rede → decodificação → Metal;
  - no loopback, com a imagem comparada com a origem;
  - entre os dois Macs pelo Wi-Fi, com o iMac desenhando fora da tela.
- A GPU do iMac desenha os quadros que o hardware decodifica.

### O que falta
Ver a tela de verdade no iMac, dar as permissões do macOS e usar por alguns minutos.

### Antes de começar
- O Controle Universal desligado nos dois Macs, como nas medições anteriores.
- O iMac em **Ajustes do Sistema → Monitores → "parece 2048 × 1152"** (o padrão dele). Só assim a imagem fica pixel a pixel.

### Passos
1. **Assinar e instalar.** No Terminal do MacBook:
   ```
   cd ~/Desktop/2Displays
   scripts/empacotar
   ```
   - O fim deve ser "✓ emissor instalado e conferido" e "✓ receptor instalado e conferido no iMac".
2. **Abrir o receptor no iMac.**
   - Abra **TelaExtra Receptor** (Finder → Pasta Pessoal → Aplicativos).
   - **Rede Local:** se o macOS perguntar se o app pode acessar a rede local, clique **Permitir**.
   - Deve aparecer a tela cheia preta com "Aguardando conexão do MacBook…" e "Visível na rede como “<nome do iMac>”".
3. **Abrir o emissor no MacBook.**
   - Abra **TelaExtra** (Finder → Pasta Pessoal → Aplicativos).
   - **Rede Local:** se o macOS perguntar, clique **Permitir**.
   - Em "Receptor", deve aparecer o nome do iMac.
4. **Conectar e dar a Gravação de Tela, só na primeira vez.**
   - Clique **Conectar**.
   - Na primeira vez, o macOS pede a **Gravação de Tela**:
     1. Em **Ajustes do Sistema → Privacidade e Segurança → Gravação de Tela e Áudio do Sistema**, ligue o **TelaExtra**.
     2. Se o macOS pedir para encerrar e reabrir o app, aceite.
     3. Abra o TelaExtra de novo e clique **Conectar**.
5. **Conferir a tela no iMac.** Ao conectar:
   - **No MacBook:**
     - aparece um monitor novo, "TelaExtra", à direita da tela;
     - fica o indicador roxo de gravação na barra de menus.
   - **No iMac:** a tela de espera dá lugar à mesa (desktop) do monitor virtual.
   - Confira, um a um:
     1. **Janela:** arraste uma janela do MacBook para a direita. Ela aparece no iMac, e o cursor do MacBook também.
     2. **Ajustes do MacBook:** em **Ajustes do Sistema → Monitores**, o monitor "TelaExtra" aparece em "2048 × 1152".
     3. **Aviso amarelo:** nenhum aviso amarelo no topo do iMac. Se aparecer um, me mande o texto: ele diz que o iMac não está em "parece 2048 × 1152".
     4. **Nitidez:** o texto fica no tamanho certo e sem borrão de escala.
        - O realce colorido de código pode ter bordas de cor um pouco borradas: é do HEVC 4:2:0, e a nitidez total vem na Fase 2.
     5. **Movimento:** role um texto longo (VS Code ou Safari) no iMac e mexa o mouse sobre ele. Repare no atraso e nas travadas.
     6. **Números:** na janela do TelaExtra no MacBook, a linha de números muda a cada segundo. Anote o que aparece com mais frequência em "atraso até a tela p50 … p95 …" e em "descartados".
6. **Usar uns 3 a 5 minutos** com janelas de verdade no iMac. O resumo dessa sessão vai para o `NOTES.md`.
   - Deixe o iMac parado um tempo, sem mexer nele: a tela não deve apagar durante a sessão.
7. **Desconectar.** Clique **Desconectar**.
   - **No MacBook:** o monitor "TelaExtra" some, as janelas voltam para a tela do MacBook e o indicador roxo some.
   - **No iMac:** volta "Aguardando conexão do MacBook…", com "Conexão encerrada pelo MacBook.".
   - A janela do TelaExtra diz onde salvou o resumo da sessão (`~/Library/Caches/TelaExtra/sessoes/…`).
8. **Encerrar conectado.** Conecte de novo e encerre o TelaExtra com ⌘Q.
   - O monitor virtual deve sumir do mesmo jeito.
   - O iMac deve voltar à espera.
9. **Me diga:**
   - se cada passo deu o esperado;
   - o texto exato de qualquer mensagem ou aviso diferente;
   - os números que você anotou no passo 5;
   - como ficou a imagem: nitidez, cores, atraso perceptível, travadas.

   Eu leio o resumo da sessão em `~/Library/Caches/TelaExtra/sessoes/` e passo os números para o `NOTES.md`.
