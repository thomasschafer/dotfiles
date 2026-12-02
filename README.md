# dotfiles

## macOS

```sh
git clone https://github.com/thomasschafer/dotfiles.git ~/Development/Personal/dotfiles
cd ~/Development/Personal/dotfiles
./setup.sh personal
```

## Vendored skills

Skills in `skills/` with an `upstream.toml` are copied from other GitHub repos, pinned to a commit, with their description overridden so they trigger alongside the other skills here. Don't edit their files by hand. To update one, run `skills/vendor.py status`, review upstream's changes with `skills/vendor.py diff <skill>`, then apply exactly the commit you reviewed with `skills/vendor.py apply <skill> <commit>`. To change a description, edit `upstream.toml` and apply the pinned commit again.
