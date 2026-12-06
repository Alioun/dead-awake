# Design mocks

The mocks for Dead Awake live in the Paper file "Dead Awake Mocks". This folder holds exports of the artboards to build. Each image has a `.tsx` file beside it with Paper's code export, which gives exact sizes and colours.

| Export | Paper page | Shows |
| --- | --- | --- |
| `popover-dark` | [Visual design built around running work](https://app.paper.design/file/01M95MVE2DP214SC38KNJ1S0T7/p-1-0) | The menu bar popover with three sessions: one waiting, one working and one build |
| `popover-empty-dark` | same page | The popover when nothing runs |
| `run-report-dark` | same page | The run report window |
| `menu-bar-icon` | same page | Three glyph options in five states. The closed laptop in the top row is the chosen one |

The decision behind these mocks is recorded on the issue [Visual design built around running work](https://github.com/Alioun/dead-awake/issues/9).

The `.tsx` files are references for porting the layout to SwiftUI. Nothing compiles or imports them.
