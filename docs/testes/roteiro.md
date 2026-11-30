# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.6.0 · Alpha · Pareamento e sessão cifrada (#10) · nos dois Macs · rodada 4

### Já conferido
- **Nas rodadas 1 a 3, por você:**
  - o pareamento e a sessão cifrada;
  - o campo "000 000";
  - a conexão automática no sexto dígito.
- **Pela automação:** a chave é lida uma vez só, por mais que a janela se atualize.

### O que mudou desde a rodada 3
- **Leitura do Keychain:** os apps liam o Keychain a cada atualização da janela, e o macOS pedia a senha das chaves sem parar. Agora leem uma vez por abertura.
- **Um item só:** o identificador do Mac, que não é segredo, saiu do Keychain.
- **Item com nome novo:** os apps não leem mais os itens antigos, por isso nunca mais perguntam por eles. Por isso, você **pareia uma vez de novo** nesta rodada.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
2. **Parear de novo, uma vez.**
   1. Abra os dois apps. O iMac deve dizer "Nenhum MacBook pareado ainda: aperte P para parear."
   2. Aperte **P** no iMac, clique **Parear** no MacBook e digite o código. O monitor deve aparecer sozinho.
   - **Pedido do Keychain:** o macOS **não** deve pedir a senha das chaves em nenhum momento deste passo.
3. **Usar um pouco, fechar e abrir de novo.**
   1. Encerre os dois apps com ⌘Q e abra de novo.
   2. Clique **Conectar**.
   - **Pedido do Keychain:** de novo, nenhum pedido.
4. **Opcional, limpar os itens antigos.** Em **Acesso às Chaves**, busque "2Displays" e abra cada item com duplo clique.
   - **Pode apagar:** o campo "Onde" é exatamente "local.2displays.pairing" ou "local.2displays.device". Esses itens não são mais usados.
   - **Não apague:** o item cujo "Onde" é "local.2displays.pairing-key", que é o pareamento atual.
   - Na dúvida, deixe tudo como está: os antigos não atrapalham.
5. **Me diga** se o pedido do Keychain apareceu em algum momento.
   - **Daqui em diante:** depois de cada atualização dos apps (`scripts/empacotar`), o macOS deve pedir a senha das chaves **uma vez** por Mac. Clique "Permitir Sempre", e ele não pergunta mais até a próxima atualização.
