# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.5.1 · Alpha · O nome 2Displays (#14) · nos dois Macs

### Já conferido
- **Testes:** todos rodam com os nomes novos. Um teste confere que o nome antigo só ficou no certificado e nas linhas que tratam dos apps antigos.
- **Builds:** os dois apps compilam em release.
- **Sessão de teste entre os dois Macs, com a sonda renomeada:**
  - o MacBook achou o iMac pelo serviço novo, `_2displays._tcp`;
  - o vídeo passou de ponta a ponta.
- **Pastas:** já foram trocadas.
  - **No MacBook:** `~/Library/Caches/2Displays/`, com os resumos das sessões e os arquivos da sonda.
  - **No iMac:** `~/2Displays/`.

### O que falta
- Instalar os apps com o nome novo.
- Dar de novo as permissões do macOS: os apps têm identificadores novos.
- Ver os nomes novos na tela.

### Passos
1. **Fechar os apps antigos e instalar.**
   1. Encerre o **TelaExtra** no MacBook e o **TelaExtra Receptor** no iMac, com ⌘Q, se estiverem abertos.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - O fim deve ter estas quatro linhas:
     - "✓ emissor instalado e conferido";
     - "✓ o TelaExtra.app antigo foi para o Lixo";
     - "✓ receptor instalado e conferido no iMac";
     - "✓ o receptor antigo foi para o Lixo do iMac".
2. **Abrir o receptor no iMac.**
   - Abra **2Displays Receptor** (Finder → Pasta Pessoal → Aplicativos).
   - **Rede Local:** o macOS deve perguntar de novo. Clique **Permitir**.
   - A tela de espera deve dizer "2Displays Receptor 0.5.1".
3. **Abrir o emissor no MacBook.**
   - Abra **2Displays** (Finder → Pasta Pessoal → Aplicativos).
   - **Rede Local:** clique **Permitir**.
   - A janela deve se chamar "2Displays", e o nome do iMac deve aparecer em "Receptor".
4. **Conectar e dar a Gravação de Tela de novo.**
   1. Clique **Conectar**. O app deve dizer que falta a permissão de Gravação de Tela.
   2. Em **Ajustes do Sistema → Privacidade e Segurança → Gravação de Tela e Áudio do Sistema**, ligue o **2Displays**.
   3. Se o macOS pedir para encerrar e reabrir o app, aceite. Abra o 2Displays de novo e clique **Conectar**.
5. **Conferir os nomes e a imagem.**
   - **No MacBook:** em **Ajustes do Sistema → Monitores**, o monitor novo aparece como **"2Displays"**, no mesmo lugar do arranjo de antes.
   - **No iMac:** a imagem aparece como antes.
   - Use um pouco e encerre com **⌘Q** no MacBook.
6. **Opcional: limpar o que ficou do nome antigo.**
   - **Permissões:** em Ajustes do Sistema → Privacidade e Segurança, as entradas antigas "TelaExtra" (Gravação de Tela no MacBook e Rede Local nos dois) podem ser removidas ou desligadas.
   - **Lixo do MacBook:** os apps antigos e a pasta antiga de caches (`TelaExtra`, 2,3 GB de builds que já foram refeitos). Pode esvaziar quando quiser.
   - **Lixo do iMac:** o app antigo e o executável antigo da sonda.
7. **Me diga:**
   - se cada passo deu o esperado;
   - se o arranjo das telas continuou o mesmo;
   - o texto exato de qualquer mensagem diferente.
