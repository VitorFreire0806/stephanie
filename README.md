# S.T.E.P.H.A.N.I.E

A IA da **Tech Lab Development**. Este repositório guarda a interface de desktop da Stephanie, feita em Flutter para Windows.

![Janela da Stephanie no tema escuro limão](docs/screenshot.png)

> **Estado:** estrutura inicial. A interface já está montada, mas a Stephanie ainda não responde. A IA vai sendo construída aos poucos.

## O que já existe

- **Título** S.T.E.P.H.A.N.I.E no topo da janela.
- **Rede de partículas 3D** no centro: 500 pontos se movem livremente dentro de um cubo invisível de 800 unidades. Quando dois pontos ficam a menos de 150 unidades, uma linha os liga; quanto mais longe, mais fraca a linha. O conjunto gira devagar no eixo vertical e a câmera tem perspectiva de 45°.
  - O movimento segue o tempo real, não a taxa de quadros.
  - Um botão pausa e retoma a animação, que também pausa sozinha com a janela minimizada.
  - Se o sistema estiver com animações reduzidas, a rede começa parada.
- **Cards laterais:** três de cada lado, ainda vazios, reservados para os próximos módulos.
- **Caixa de texto** na base, para as futuras conversas com a Stephanie. Por enquanto nada é enviado.
- **Três temas:** claro, escuro limão (`#C5FF3D`) e escuro vermelho (`#FF1E24`), escolhidos pelas bolinhas no canto superior direito.

## Como rodar

Requisitos:

- [Flutter](https://docs.flutter.dev/get-started/install/windows) no canal stable (3.50 ou mais novo)
- Visual Studio 2022 (ou as Build Tools) com a carga de trabalho **Desenvolvimento para desktop com C++**

```powershell
flutter pub get
flutter run -d windows
```

Para gerar o executável:

```powershell
flutter build windows --release
```

O programa fica em `build\windows\x64\runner\Release\stephanie.exe`.

Testes e análise:

```powershell
flutter analyze
flutter test
```

## Estrutura

```
lib/
  main.dart                     tela principal: título, cards, rede e caixa de texto
  theme.dart                    paletas dos três temas
  widgets/
    particle_network.dart       rede de partículas 3D (simulação e desenho)
    panels.dart                 cards vazios, caixa de texto e seletor de tema
assets/branding/                logo TL da Tech Lab (fonte do ícone do app)
windows/                        projeto nativo do Windows (gerado pelo Flutter)
test/                           teste da estrutura da tela
```

> Nesta versão do Flutter o Material Design vem do pacote `material_ui`. Por isso os imports são `package:material_ui/material_ui.dart`, e não `package:flutter/material.dart`.

## Marca

O ícone do aplicativo e o arquivo em `assets/branding/` são o logo TL da Tech Lab Development. Eles são marca da Tech Lab e não fazem parte do código aberto deste repositório.
