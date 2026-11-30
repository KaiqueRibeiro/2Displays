# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.4.0 · Alpha · Apps assinados (#8) · nos dois Macs

A automação já montou os dois apps, conferiu a assinatura ad hoc, as arquiteturas e o `Info.plist`, e rodou o autoteste do receptor no iMac. Falta o que só você pode fazer: assinar com o seu certificado e abrir os apps.

Os apps ainda não mostram vídeo; isso chega na 0.5.0 (#9).

1. **Assinar e instalar.** No Terminal do MacBook:
   ```
   cd ~/Desktop/2Displays
   scripts/empacotar
   ```
   - Na primeira vez, o macOS pergunta se o `codesign` pode usar a chave "TelaExtra Dev". Digite a senha do Mac e clique **Sempre Permitir**.
   - O fim deve ser "✓ emissor instalado e conferido" e "✓ receptor instalado e conferido no iMac".
2. **Abrir o emissor no MacBook.**
   - Finder → Ir → Pasta Pessoal → Aplicativos → **TelaExtra**. Ou procure "TelaExtra" no Spotlight.
   - Abre uma janela "TelaExtra 0.4.0", com o texto e o botão Sair.
   - ⌘Q encerra.
3. **Abrir o receptor no iMac.**
   - Finder → Ir → Pasta Pessoal → Aplicativos → **TelaExtra Receptor**.
   - Abre em tela cheia preta, com "Aguardando conexão do MacBook…".
   - Esc sai da tela cheia, e ⌘Q encerra.
4. **Avisos do macOS.** Os apps foram copiados sem quarentena, então nenhum aviso de "desenvolvedor não identificado" deve aparecer. Se aparecer algum, me mande o texto exato.
5. **Me diga:**
   - se cada passo deu o esperado;
   - o que apareceu diferente, com o texto exato da mensagem se houver alguma.
