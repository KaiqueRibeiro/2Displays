# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.7.0 · Alpha · Painel de estatísticas (#11) e fim da Fase 1 · nos dois Macs · rodada 1

### O que é novo
- **Um painel no canto superior esquerdo da tela do iMac**, por cima da imagem, com os números de cada segundo:
  - os quadros por segundo em cada etapa;
  - o bitrate;
  - os tempos de codificar, de decodificar, até chegar ao iMac e até a tela;
  - os descartes, os keyframes e a rede em uso.
- **Cada linha:** o último segundo e o "máx", o maior dos últimos 5 s.
- **Liga e desliga:**
  - pela tecla **S** no teclado do iMac;
  - ou pela caixa **Estatísticas no iMac** na janela do 2Displays no MacBook.

### Já conferido pela automação
- **Sessão completa no loopback:** com o VideoToolbox de verdade e TLS, os números dos dois lados chegam ao painel, e a caixa do MacBook chega ao iMac.
- **Sem dado pessoal:** o painel não mostra nome de pessoa, nome de computador nem endereço.
- **Mensagens:** números fora do formato fecham a conexão, e nada é aceito fora de uma sessão.
- **Leitura:** imagens geradas fora da tela, com números fictícios sobre código colorido.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - **Pedido do Keychain:** como é uma build nova, o macOS deve pedir a senha das chaves **uma vez** em cada Mac, ao conectar. Clique **Permitir Sempre**.
2. **Pela tecla S, no iMac.**
   1. Abra os dois apps e clique **Conectar**.
   2. Com o monitor estendido aparecendo, aperte **S** no teclado do iMac. O painel deve aparecer no canto superior esquerdo, com os números mudando duas vezes por segundo.
   3. Aperte **S** de novo: o painel some.
3. **Pela caixa, no MacBook.**
   1. Marque **Estatísticas no iMac** na janela do 2Displays: o painel aparece no iMac.
   2. Desmarque: ele some.
   3. Marque de novo, clique **Desconectar** e depois **Conectar**: o painel deve voltar sozinho, logo no começo.
4. **Olhe o painel por um minuto, arrastando e rolando janelas no monitor estendido.**
   - **Leitura:** dá para ler bem? O tamanho e a posição estão bons, ou ele cobre algo que você usa?
   - **Números:** os "Quadros/s" e o "Até a tela" batem, por alto, com a linha de números da janela do MacBook?
5. **Fim da Fase 1: use no dia a dia.** Esta é a última versão da Fase 1 (só vídeo).
   - **Como:** use o iMac como monitor estendido no seu trabalho normal por um tempo, uma ou mais sessões, com ou sem o painel.
   - **Números:** não precisa anotar nada. Cada sessão fica salva no MacBook, e eu analiso os resumos.
6. **Me diga:**
   - se os passos 2 a 4 funcionaram;
   - o que achou do painel;
   - como foi o uso no dia a dia: o que incomodou mais (os saltos de imagem, o texto menos nítido que num cabo HDMI, outra coisa) e em que conexão (Wi-Fi ou cabo).
   - Com isso, eu fecho a Fase 1 e abro o plano da Fase 2 (qualidade "quase HDMI").
