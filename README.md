# Forestry AI - FS25

An AI lumberjack crew for Farming Simulator 25. Mark the trees, set the log piles, press one key: the crew fells every marked tree, trims the branches, cuts the logs to the length you choose and stacks them in piles, with chainsaw and felling sounds.

## Features
- **Mark trees** with the spray can, one by one with a key, or all trees around you in a radius
- **Filters**: minimum trunk thickness and tree species
- **One pile per log length** (up to 4): 3 m logs go to one pile, 10 m logs to another
- **Works in batches**: up to 8 workers cut trees at the same time, batch after batch
- **Delimbing** of the whole trunk, then cutting to the chosen lengths
- **Short animation, no characters**, with chainsaw and tree-fall sounds
- **Only your land**: trees and stumps on land you do not own are skipped
- **Stump removal**: mark all stumps in the radius, then remove them
- **Final report** with totals (trees felled, logs per length)
- Optional **fee per felled tree**
- Ground frame around every pile, status and settings on screen
- Multiplayer supported

## Controls (can be changed in the game controls)
| Key | What it does |
|---|---|
| Spray can | Every sprayed tree is marked |
| `Alt + T` | Mark / unmark the tree you look at |
| `Alt + M` | Mark all trees around you within the radius (uses the filters) |
| `Alt + V` | Unmark the trees within the radius |
| `Alt + N` | Unmark everything |
| `Alt + O` | Set the pile for the selected log length |
| `Alt + U` | Remove the pile nearest to you |
| `Alt + L` | Cycle the log length (3, 4, 5, 6, 8, 10 m) |
| `Alt + K` | Start / stop the crew |
| `Alt + R` | Area radius (15, 30, 50, 80 m) |
| `Alt + F` | Minimum trunk thickness (off, 20, 30, 40, 50 cm) |
| `Alt + E` | Species filter |
| `Alt + C` | Crew size (1 to 8) |
| `Alt + S` | Animation speed (x1, x1.5, x2, x3) |
| `Ctrl + Alt + Z` | Mark all stumps in the radius |
| `Ctrl + Alt + K` | Remove the marked stumps |

## Console
`faiLength <m>`, `faiMark`, `faiPile`, `faiUnpile`, `faiStart`, `faiStop`, `faiClear`, `faiArea`, `faiUnarea`, `faiFee <amount>`, `faiSetting radius|diameter|species|crew|speed`, `faiStump`, `faiStumps`, `faiFlip`, `faiStatus`

## Install
Download **FS25_ForestryAI.zip** from the [latest release](../../releases/latest) and put it in your `mods` folder. Do not unzip it.

## Info
- Game: Farming Simulator 25
- Multiplayer supported
- Languages: English, Romanian, German, French
- Author: **FS Modding**
