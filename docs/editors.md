# Editor support for iglot

syntax highlighting for `.iglot` files. there are two setups in `editors/`, pick whichever your editor speaks:

| setup | what it is | use it for |
| --- | --- | --- |
| tmLanguage json | a TextMate grammar, regex based | VSCode, shiki, anything that eats TextMate grammars |
| tree-sitter | the full grammar set, real parser | neovim, helix, anything with tree-sitter support |

tree-sitter is the better one (it actually parses the code instead of pattern matching on it), but TextMate is way easier to get running. both are here, use what you need.

```
editors/
  textmate-iglot/
    iglot.tmLanguage.json     TextMate grammar
  tree-sitter-iglot/        tree-sitter grammar set
    grammar.js
    queries/
      highlights.scm
    src/
```

## Staying fresh with codeberg

both setups can pull straight from the repo on codeberg instead of a local clone, so your highlighting follows the latest grammar without you copying files around:

- TextMate: https://codeberg.org/caelondev/iglot/raw/branch/main/editors/textmate-iglot/iglot.tmLanguage.json
- tree-sitter: https://codeberg.org/caelondev/iglot (grammar lives in `editors/tree-sitter-iglot`)

`branch/main` always gives you the newest version. if you want it frozen instead, swap `branch/main` for `commit/<hash>` in the raw url, and set `revision = "<hash>"` for tree-sitter. each section below has the remote option next to the local one.

## TextMate (VSCode)

VSCode needs the grammar wrapped in an extension. the lazy local way:

1. make a folder `~/.vscode/extensions/iglot/`
2. copy `iglot.tmLanguage.json` into `syntaxes/` inside it
3. add a `package.json` next to it:

```json
{
  "name": "iglot",
  "displayName": "iglot",
  "version": "0.0.1",
  "engines": { "vscode": "^1.80.0" },
  "contributes": {
    "languages": [
      {
        "id": "iglot",
        "aliases": ["iglot"],
        "extensions": [".iglot"]
      }
    ],
    "grammars": [
      {
        "language": "iglot",
        "scopeName": "source.iglot",
        "path": "./syntaxes/iglot.tmLanguage.json"
      }
    ]
  }
}
```

4. restart VSCode (or run "developer: reload window")

the `scopeName` has to match the `scopeName` field inside the json file. if highlighting doesn't show up, check that first.

### Remote (codeberg)

VSCode can't load a grammar from a url by itself, so skip step 2 and download the file instead:

```sh
mkdir -p ~/.vscode/extensions/iglot/syntaxes
curl -L -o ~/.vscode/extensions/iglot/syntaxes/iglot.tmLanguage.json \
  https://codeberg.org/caelondev/iglot/raw/branch/main/editors/textmate-iglot/iglot.tmLanguage.json
```

you still need the `package.json` from step 3. to update later, run the same `curl` again and reload the window.

### Shiki / Web

shiki loads TextMate json directly, so for blogs and docs sites you can just hand it the file:

```ts
import grammar from "./editors/textmate-iglot/iglot.tmLanguage.json";

const highlighter = await createHighlighter({
  themes: ["github-dark"],
  langs: [{ ...grammar, name: "iglot" }],
});
```

or fetch it from codeberg at build time so the site always uses the latest grammar:

```ts
const url =
  "https://codeberg.org/caelondev/iglot/raw/branch/main/editors/textmate-iglot/iglot.tmLanguage.json";
const grammar = await (await fetch(url)).json();

const highlighter = await createHighlighter({
  themes: ["github-dark"],
  langs: [{ ...grammar, name: "iglot" }],
});
```

## tree-sitter (neovim)

you need the tree-sitter cli and a c compiler (nvim-treesitter compiles the parser locally).

### 1. Generate the parser

only needed if you changed `grammar.js`. skip this if you use the codeberg option below:

```sh
cd editors/tree-sitter-iglot
tree-sitter generate
```

### 2. register the parser

filetype first, so neovim knows what a `.iglot` file is:

```lua
vim.filetype.add({ extension = { iglot = "iglot" } })
```

then point nvim-treesitter at the grammar. on the `main` branch of nvim-treesitter (what recent lazyvim uses):

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "TSUpdate",
  callback = function()
    require("nvim-treesitter.parsers").iglot = {
      install_info = {
        path = "~/path/to/iglot/editors/tree-sitter-iglot",
      },
    }
  end,
})
```

on the old `master` branch it looks like this instead:

```lua
local parser_config = require("nvim-treesitter.parsers").get_parser_configs()
parser_config.iglot = {
  install_info = {
    url = "~/path/to/iglot/editors/tree-sitter-iglot",
    files = { "src/parser.c" },
  },
  filetype = "iglot",
}
```

#### Remote (codeberg)

no clone needed. use the repo url plus the grammar's subdirectory (`location`), not the web page url of the folder. `main` branch:

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "TSUpdate",
  callback = function()
    require("nvim-treesitter.parsers").iglot = {
      install_info = {
        url = "https://codeberg.org/caelondev/iglot",
        location = "editors/tree-sitter-iglot",
        branch = "main",
      },
    }
  end,
})
```

`master` branch:

```lua
local parser_config = require("nvim-treesitter.parsers").get_parser_configs()
parser_config.iglot = {
  install_info = {
    url = "https://codeberg.org/caelondev/iglot",
    location = "editors/tree-sitter-iglot",
    branch = "main",
    files = { "src/parser.c" },
  },
  filetype = "iglot",
}
```

this needs `src/parser.c` committed in the repo, since nvim-treesitter just compiles what it clones. pin it with `revision = "<hash>"` if you don't want it moving.

### 3. Install it

```vim
:TSInstall iglot
```

### 4. Queries

the parser alone does nothing visible, neovim needs the highlight queries too. copy them into your config:

```sh
mkdir -p ~/.config/nvim/queries/iglot
cp editors/tree-sitter-iglot/queries/*.scm ~/.config/nvim/queries/iglot/
```

or pull them from codeberg:

```sh
mkdir -p ~/.config/nvim/queries/iglot
curl -L -o ~/.config/nvim/queries/iglot/highlights.scm \
  https://codeberg.org/caelondev/iglot/raw/branch/main/editors/tree-sitter-iglot/queries/highlights.scm
```

open a `.iglot` file. if it's still plain, run `:InspectTree` to check the parser is attached, and `:checkhealth nvim-treesitter` if it isn't.

## updating

grammar changed? regenerate and reinstall:

```sh
cd editors/tree-sitter-iglot && tree-sitter generate
```

```vim
:TSInstall! iglot
```

on the codeberg setup, skip the generate and just run `:TSInstall! iglot` and re-run the `highlights.scm` curl.

for the TextMate one, just overwrite the json (or re-run the `curl`) and reload the editor.

