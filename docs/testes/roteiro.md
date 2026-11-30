# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.6.0 · Alpha · Pareamento e sessão cifrada (#10) · nos dois Macs

### Já conferido
- **Testes automáticos:** o pareamento inteiro e a sessão cifrada, com o serviço do receptor do app no loopback.
  - **Pareamento:** o código certo pareia; o errado é recusado; alguém no meio é detectado; fora da janela e depois de 3 tentativas, o iMac recusa.
  - **Sessão:** um MacBook sem a chave não chega à sessão; a sessão sai em TLS 1.2 com a suíte prevista.
- **TLS entre os dois Macs, numa prova:** funciona do macOS 27 para o macOS 26.
- **Tela do código no iMac:** conferida numa imagem gerada fora da tela, com dados fictícios.

### O que falta
- Parear de verdade, com o código na tela do iMac.
- Conferir que, depois, os dois Macs conectam sem parear de novo.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - O fim deve ser "✓ emissor instalado e conferido" e "✓ receptor instalado e conferido no iMac".
2. **Abrir os dois apps.**
   - **No iMac:** abra o **2Displays Receptor**. A tela de espera deve dizer "Nenhum MacBook pareado ainda: aperte P para parear."
   - **No MacBook:** abra o **2Displays** e escolha o iMac. O botão deve dizer **Parear**, e não Conectar.
3. **Parear com a janela fechada.**
   - Clique **Parear** sem mexer no iMac.
   - O MacBook deve dizer "No iMac, aperte P na tela do 2Displays Receptor para abrir o pareamento…".
4. **Abrir o pareamento e errar o código de propósito.**
   1. **No iMac:** aperte **P**. Deve aparecer "Pareamento aberto por 2 minutos".
   2. **No MacBook:** clique **Parear**.
      - **No iMac:** aparece um código grande de 6 dígitos, com "Digite este código no 2Displays do “<seu MacBook>”."
      - **No MacBook:** aparece o campo "Código do iMac".
   3. Digite um código **diferente** do que está no iMac e clique **Confirmar**.
      - **No MacBook:** "O código não confere com o do iMac, e o pareamento foi cancelado…".
      - **No iMac:** "O pareamento não deu certo… O pareamento continua aberto: tente de novo no MacBook."
5. **Parear de verdade.**
   1. No MacBook, clique **Parear** de novo. O iMac mostra um código **novo**.
   2. Digite esse código e clique **Confirmar**.
      - **No MacBook:** "Pareado com “<seu iMac>”. Agora clique Conectar." O botão passa a dizer **Conectar**.
      - **No iMac:** "Pareado com “<seu MacBook>”."
   - Se o macOS perguntar sobre o Keychain (as chaves), clique **Sempre Permitir** e me diga que perguntou.
6. **Conectar e usar.**
   - Clique **Conectar**. Deve funcionar como na 0.5.1, agora cifrado. Use uns minutos.
   - Encerre o 2Displays com **⌘Q**.
7. **Abrir de novo, sem parear.**
   - Feche e abra os dois apps.
   - **No iMac:** a tela de espera diz "Pareado com “<seu MacBook>”".
   - **No MacBook:** o botão já diz **Conectar**. Conecte, confira a imagem e encerre.
8. **Me diga:**
   - se cada passo deu o esperado;
   - o texto exato de qualquer mensagem diferente;
   - se notou alguma diferença na imagem ou no atraso em relação à 0.5.1.

   Os números saem dos resumos das sessões em `~/Library/Caches/2Displays/sessoes/`, e eu os comparo com os da 0.5.0.
