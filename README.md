# Elixir ou Haskell? Uma Análise Comparativa de Eficiência Energética em um Sistema Web Financeiro

Este repositório reúne as aplicações web em Elixir e Haskell com renderização no servidor sem JavaScript, os módulos nativos de medição energética via Intel RAPL, os resultados coletados, o script de geração dos gráficos e o artigo científico em LaTeX.

## Estrutura do Projeto

- codicoFOnte/api_elixir/: aplicação web SSR e módulo nativo de benchmark em Elixir com Plug e Bandit.
- codicoFOnte/api-haskell/: aplicação web SSR e módulo nativo de benchmark em Haskell com GHC e Network.Socket.
- codicoFOnte/monitor/: arquivos results.txt e results_ops.txt com as medições e o script plot_charts.py para gerar os gráficos.
- dataset/archive/: pasta onde deve ser colocado o CSV original do PaySim (não enviado ao Git pelo tamanho).
- relatorio/: código-fonte LaTeX (artigo.tex), referências (refs.bib) e PDF compilado (artigo.pdf).

## Pré-requisitos

- Elixir 1.18.3 ou superior com Erlang/OTP 27
- GHC 9.10.3 ou superior com os pacotes padrão bytestring, containers, network e time
- Python 3 com matplotlib e numpy para gerar os gráficos
- Sistema Linux com acesso ao sensor Intel RAPL em /sys/class/powercap/intel-rapl:0/energy_uj (via sudo)
- TeX Live e latexmk, caso queira recompilar o artigo em PDF

## Passo a Passo para Reproduzir os Experimentos

### Passo 1: Clonar o repositório e baixar o dataset

Clone este repositório e acesse a pasta do projeto:

```bash
git clone https://github.com/Naliat/TrabArtigoQualidadeSoftware.git
cd TrabArtigoQualidadeSoftware
```

Baixe o dataset público PaySim no Kaggle pelo link https://www.kaggle.com/datasets/ealaxi/paysim1, extraia o arquivo PS_20174392719_1491204439457_log.csv e coloque-o dentro da pasta dataset/archive/:

```bash
mkdir -p dataset/archive
mv /caminho/para/PS_20174392719_1491204439457_log.csv dataset/archive/
```

### Passo 2: Compilar as aplicações em Elixir e Haskell

Compile o projeto em Elixir:

```bash
cd codicoFOnte/api_elixir
mix deps.get
MIX_ENV=prod mix compile
```

Em seguida, compile o binário nativo em Haskell:

```bash
cd ../api-haskell
ghc -O2 -threaded -rtsopts Main.hs -o servidor
```

### Passo 3: Executar os benchmarks na ordem correta

Importante: execute primeiro o Elixir e depois o Haskell. O módulo em Elixir cria e sobrescreve os arquivos results.txt e results_ops.txt, enquanto o binário em Haskell acrescenta suas medições ao final desses mesmos arquivos. Para leitura direta dos sensores físicos Intel RAPL, recomenda-se fechar aplicativos gráficos e rodar com sudo em uma sessão de terminal isolada.

1. Rodar o benchmark nativo em Elixir (a partir de codicoFOnte/api_elixir):

```bash
cd codicoFOnte/api_elixir
sudo MIX_ENV=prod mix run --no-start -e "ApiElixir.Benchmark.run()"
```

2. Rodar o benchmark nativo em Haskell (a partir de codicoFOnte/api-haskell):

```bash
cd ../api-haskell
sudo ./servidor --benchmark +RTS -N
```

Ao final desta etapa, os arquivos codicoFOnte/monitor/results.txt e codicoFOnte/monitor/results_ops.txt conterão todas as medições de tempo, vazão, uso de CPU, memória RSS, energia em Joules e EDP nas escalas de 100k, 1M, 3M e 6,36M registros, além das seis operações isoladas.

### Passo 4: Gerar os gráficos do artigo

Execute o script Python que lê os arquivos .txt gerados no Passo 3 e cria os três gráficos em PDF dentro de codicoFOnte/monitor/:

```bash
cd ../monitor
python3 plot_charts.py
```

Os arquivos gerados são fig_energy_throughput.pdf, fig_cpu_memory.pdf e fig_ops.pdf.

## Como Rodar as Aplicações Web no Navegador (Opcional)

Caso queira abrir o sistema web SSR interativamente no navegador, inicie os servidores sem a flag de benchmark.

Para iniciar o servidor Elixir na porta 4001:

```bash
cd codicoFOnte/api_elixir
PORT=4001 MIX_ENV=prod mix run --no-halt
```

Para iniciar o servidor Haskell na porta 4000:

```bash
cd codicoFOnte/api-haskell
PORT=4000 ./servidor +RTS -N
```

As principais rotas disponíveis no navegador são /, /ui/transactions?offset=0&limit=20, /ui/filter?start_step=1&end_step=168, /ui/by-category, /ui/top?n=10 e /ui/report.

## Como Recompilar o Artigo em PDF (Opcional)

```bash
cd relatorio
latexmk -pdf -g -interaction=nonstopmode artigo.tex
```
