# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.6.0 · Alpha · Pareamento e sessão cifrada (#10) · nos dois Macs · rodada 3

### Já conferido
- **Nas rodadas 1 e 2, por você:**
  - o pareamento e a sessão cifrada;
  - a reconexão sem parear;
  - o campo no formato "000 000";
  - o Parear com o iMac já pareado.
- **Pela automação:**
  - o iMac reabre a escuta de vídeo com a chave nova antes de o MacBook saber que o pareamento terminou;
  - uma conexão logo depois do pareamento passa.

### O que mudou desde a rodada 2
- No sexto dígito, o MacBook pareia **e conecta sozinho**: o monitor estendido aparece sem clicar Conectar.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
2. **Parear e ver o monitor aparecer.**
   1. Abra os dois apps.
   2. No iMac, aperte **P**. O botão do MacBook vira **Parear**; clique nele.
   3. Digite o código do iMac. No sexto dígito:
      - **No MacBook:** "Pareado com “<seu iMac>”. Conectando…", e depois "Conectado…".
      - **Monitor:** o monitor "2Displays" aparece, e a imagem vai para o iMac, sem clicar Conectar.
   - Se aparecer "(tentativa 2)" ou mais, é normal; me conte quantas vezes apareceu.
3. **Usar um pouco e encerrar** com ⌘Q.
4. **Me diga** se ficou como você queria.
