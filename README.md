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
| `cache` | Cache zune host package downloads (`true` / `false`) | `true` |
| `cache-dependency-path` | Path(s) to `package.luau` file(s) or directories for the cache key | `""` |
| `cache-key` | Extra cache key segment (e.g. matrix target) | `""` |

## Outputs

| Name | Description |
| --- | --- |
| `version` | Installed zune release tag (e.g. `v0.6.1`) |
| `path` | Path to the installed zune runtime directory |
| `cache-hit` | Whether an exact match was found in the package cache (`true` / `false`) |
| `cache-path` | Host zune package cache directory |
