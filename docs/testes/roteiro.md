# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.1.0 · PoC · Monitor virtual (#1) · só no MacBook

A automação já conferiu que o monitor nasce em 2048×1152 pt / 4096×2304 px a 60 Hz, com escala 2, e que some ao encerrar. Falta o que só você vê: os Ajustes do Sistema e o comportamento das janelas.

**Antes:** o monitor virtual ainda não tem imagem (isso é a Fase 1). Uma janela levada para lá some da sua vista até você encerrar a sonda.

1. **Ligar.** No Terminal do MacBook:
   ```
   cd ~/Desktop/2Displays
   scripts/probe display
   ```
   - Deve mostrar "HiDPI 2048×1152 ativo: sim" e "Monitor ligado. Ctrl+C encerra."
   - Deixe esse Terminal aberto.
2. **Ajustes do Sistema → Monitores.**
   - Aparece um segundo monitor chamado **TelaExtra**, ao lado da tela interna.
   - Selecionado, a resolução marcada é **2048 × 1152**.
   - Em "Organizar…", arraste o TelaExtra para o outro lado da tela interna e confirme. O arranjo muda e continua como você deixou.
3. **Janela no monitor virtual.**
   - Arraste uma janela qualquer (o Finder, por exemplo) pela borda da tela interna voltada para o TelaExtra, até ela sair da sua vista.
   - **Para ver onde ela foi:** Cmd+Shift+3. O macOS grava uma captura por monitor, e a do TelaExtra deve mostrar a janela.
   - Apague essas capturas depois: elas são da sua tela real.
4. **Desligar.**
   - No Terminal, Ctrl+C. Deve aparecer "Monitor removido."
   - A janela volta para a tela interna.
   - O TelaExtra some de Ajustes → Monitores.
5. **Me diga:**
   - se cada passo deu o esperado;
   - o que apareceu diferente, com o texto exato da mensagem se houver alguma.
