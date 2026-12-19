# setup-zune

Installs [zune](https://github.com/Scythe-Technology/zune) runtime in CI and add it to `PATH`.

## Usage

### GitHub Actions

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: Scythe-Technology/setup-zune@v1
    with:
      version: latest # optional, e.g. "0.6.1" or "v0.6.1"
  - run: zune info
```

### Codeberg / Forgejo Actions

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: https://github.com/Scythe-Technology/setup-zune@v1
    with:
      version: latest
  - run: zune info
```

## Inputs

| Name | Description | Default |
| --- | --- | --- |
| `version` | zune release version to install (`latest`, `v0.6.1`, `0.6.1`) | `latest` |

## Outputs

| Name | Description |
| --- | --- |
| `version` | Installed zune release tag (e.g. `v0.6.1`) |
| `path` | Path to the installed zune runtime directory |
