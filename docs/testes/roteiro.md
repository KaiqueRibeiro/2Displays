# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.8.0 · Beta · Medições para o modo sem perdas (#18) · nos dois Macs · rodada 1

### O que é novo
- **Nada muda no que você vê.** O MacBook passa a anotar, a cada segundo da sessão, o que mudou na tela: só números, nenhum pixel. Com eles, eu dimensiono o modo sem perdas da próxima versão.

### Já conferido pela automação e pelas sondas
- **Compressão:** dos pedaços de tela nos dois Macs, com a ida e volta exata.
- **Rede:** a vazão do MacBook até o iMac com TLS. Com o Wi-Fi calmo, sobram uns 820 Mbit/s.
- **Monitor virtual:** o macOS aceita o modo "parece 2560 × 1440", que entra na 0.10.0.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - **Pedido do Keychain:** como é uma build nova, o macOS pede a senha das chaves uma vez em cada Mac, ao conectar. Clique **Permitir Sempre**.
2. **Use normalmente por uns 10 minutos ou mais**, numa sessão só, com o monitor estendido. Para os números cobrirem os casos do modo sem perdas, inclua um pouco de cada:
   - digitar num editor ou no Terminal;
   - rolar uma página ou um arquivo comprido;
   - arrastar uma janela;
   - deixar a tela parada por um tempo;
   - se puder, um vídeo tocando numa janela.
3. **Clique Desconectar** no MacBook e me avise. Não precisa anotar nada: eu leio o resumo da sessão.
