--!strict
--!optimize 2

local MAX_WALK_DEPTH = 32
local READ_CHUNK_SIZE = 65536
local MAX_EXTRA_KEY_LEN = 200
local CACHE_SCHEMA_VERSION = "v1"

local IGNORED_DIRS: { [string]: boolean } = {
    [".git"] = true,
    [".zune"] = true,
    [".hg"] = true,
    [".svn"] = true,
    ["node_modules"] = true, -- cache scanning performance slowdown...
}

local runtime_info: any = _RUNTIME
local sem: any = if type(runtime_info) == "table" and type(runtime_info.version) == "table"
    then (runtime_info.version :: any).semantic
    else nil
if
    type(sem) ~= "table"
    or (sem.major == 0 and sem.minor < 6)
    or zune == nil
    or zune.io == nil
    or zune.io.cwd == nil
then
    print("Skipping zune package cache: zune < 0.6 does not support zune package.")
    return
end

local fs = zune.fs
local io = zune.io
local mem = zune.mem
local crypto = zune.crypto
local process = zune.process
local platform = zune.platform

local cwd = io.cwd()

type ManifestEntry = { label: string, path: string }

local function log(msg: string)
    local text = `{msg}\n`
    local offset = 0
    while offset < #text do
        local wrote, err = io.stdout:write(if offset == 0 then text else mem.slice(text, offset))
        if err or wrote <= 0 then
            break
        end
        offset += wrote
    end
end

local function trim(s: string): string
    return string.match(s, "^%s*(.-)%s*$") or ""
end

local function normalizeSlash(path: string): string
    local s = string.gsub(string.gsub(path, "\\", "/"), "/+", "/")
    while string.sub(s, 1, 2) == "./" do
        s = string.sub(s, 3)
    end
    return if #s > 1 and string.sub(s, -1) == "/" then string.sub(s, 1, -2) else s
end

local function statKind(dir: Dir, path: string): string
    local ok, res = pcall(function()
        return dir:statFile(path, { follow_symlinks = true })
    end)
    return if ok and type(res) == "table" then (res :: any).kind or "none" else "none"
end

local function envVar(name: string): string?
    local val = process.env[name]
    return if val and val ~= "" then val else nil
end

local function resolveCachePkgDir(): string?
    if platform.os == "windows" then
        local base = envVar("LOCALAPPDATA")
        return if base then fs.path.join(base, "zune", "pkg") else nil
    elseif platform.os == "macos" then
        local home = envVar("HOME")
        return if home then fs.path.join(home, "Library", "Caches", "zune", "pkg") else nil
    end
    local xdg = envVar("XDG_CACHE_HOME")
    if xdg then
        return fs.path.join(xdg, "zune", "pkg")
    end
    local home = envVar("HOME")
    return if home then fs.path.join(home, ".cache", "zune", "pkg") else nil
end

local function sanitizeKeySegment(raw: string): string
    local s = string.gsub(trim(raw), "[%c%s,]+", "-")
    s = string.gsub(s, "%-+", "-")
    s = string.gsub(s, "^%-+", "")
    s = string.gsub(s, "%-+$", "")
    if #s > MAX_EXTRA_KEY_LEN then
        s = string.gsub(string.sub(s, 1, MAX_EXTRA_KEY_LEN), "%-+$", "")
    end
    return s
end

local function discoverManifests(workspace_dir: string, dep_paths_raw: string): { ManifestEntry }
    local seen: { [string]: boolean } = {}
    local manifests: { ManifestEntry } = {}

    local function add(label: string, path: string)
        local norm = normalizeSlash(label)
        if not seen[norm] then
            seen[norm] = true
            table.insert(manifests, { label = norm, path = path })
        end
    end

    local function walk(dir: Dir, dir_abs: string, prefix: string, depth: number)
        if depth > MAX_WALK_DEPTH then
            return
        end
        local ok_iter, iter = pcall(function()
            return dir:iterate()
        end)
        if not ok_iter or not iter then
            return
        end

        while true do
            local entry = iter:next()
            if not entry then
                break
            end
            local name, kind = entry.name, entry.kind
            local rel = if prefix == "" then name else `{prefix}/{name}`
            local abs = fs.path.join(dir_abs, name)

            if kind == "directory" and not IGNORED_DIRS[name] then
                local ok_sub, sub = pcall(function()
                    return dir:openDir(name, { iterate = true })
                end)
                if ok_sub and sub then
                    walk(sub, abs, rel, depth + 1)
                    sub:close()
                end
            elseif
                name == "package.luau" and (kind == "file" or (kind == "sym_link" and statKind(dir, name) == "file"))
            then
                add(rel, abs)
            end
        end
    end

    local function scanRoot(root_abs: string, prefix: string)
        local ok_dir, dir = pcall(function()
            return cwd:openDir(root_abs, { iterate = true })
        end)
        if ok_dir and dir then
            walk(dir, root_abs, prefix, 0)
            dir:close()
        end
    end

    if trim(dep_paths_raw) == "" then
        scanRoot(workspace_dir, "")
    else
        for line in string.gmatch(dep_paths_raw, "[^\r\n]+") do
            local item = trim(line)
            if item == "" then
                continue
            end
            local full = if fs.path.isAbsolute(item) then item else fs.path.join(workspace_dir, item)
            local kind = statKind(cwd, full)
            if kind == "file" then
                add(item, full)
            elseif kind == "directory" then
                scanRoot(full, normalizeSlash(item))
            else
                log(`::warning::cache-dependency-path entry not found: {item}`)
            end
        end
    end

    table.sort(manifests, function(a: ManifestEntry, b: ManifestEntry)
        return a.label < b.label
    end)
    return manifests
end

local function hashManifests(manifests: { ManifestEntry }): string
    local hasher = crypto.createHash("sha256")
    local chunk = buffer.create(READ_CHUNK_SIZE)

    for _, entry in manifests do
        hasher:update(entry.label)
        hasher:update("\0")

        local file = cwd:openFile(entry.path, { mode = "r" })
        local offset = 0
        while true do
            local n, err = file:readPositional(offset, chunk)
            if err then
                file:close()
                error(`failed to read {entry.path}: {err}`, 0)
            end
            if n == 0 then
                break
            end
            hasher:update(mem.slice(chunk, 0, n))
            offset += n
        end
        file:close()

        hasher:update("\0")
    end

    return hasher:digest("hex")
end

local function writeGithubOutputs(entries: { { string } })
    local out_path = process.env.GITHUB_OUTPUT
    if not out_path or out_path == "" then
        return
    end

    local parts: { string } = {}
    for _, pair in entries do
        local key, clean = pair[1], string.gsub(pair[2], "\r", "")
        if string.find(clean, "\n", 1, true) then
            local delim = `ghadelimiter_{crypto.uuid.v4()}`
            table.insert(parts, `{key}<<{delim}\n{clean}\n{delim}\n`)
        else
            table.insert(parts, `{key}={clean}\n`)
        end
    end
    local payload = table.concat(parts)

    local file = cwd:createFile(out_path, { truncate = false, read = true })
    local pos, written = file:size(), 0
    while written < #payload do
        local n, err =
            file:writePositional(pos + written, if written == 0 then payload else mem.slice(payload, written))
        if err or n <= 0 then
            file:close()
            error(`failed to write GITHUB_OUTPUT: {err or "short write"}`, 0)
        end
        written += n
    end
    file:close()
end

local function main()
    local cache_pkg_dir = resolveCachePkgDir()
    if not cache_pkg_dir then
        log("::warning::Could not resolve zune host package cache directory; skipping cache.")
        writeGithubOutputs({ { "enabled", "false" } })
        return
    end

    local workspace_dir = process.args[2]
    if not workspace_dir or workspace_dir == "" then
        workspace_dir = process.env.GITHUB_WORKSPACE or "."
    end

    local extra_key = sanitizeKeySegment(process.env.ZUNE_CACHE_KEY or "")
    local manifests = discoverManifests(workspace_dir, process.env.ZUNE_CACHE_DEPENDENCY_PATH or "")

    if #manifests == 0 and extra_key == "" then
        log(
            "No package.luau found; skipping zune package cache (run actions/checkout before setup-zune or set cache-key to enable)."
        )
        writeGithubOutputs({
            { "enabled", "false" },
            { "path", cache_pkg_dir },
        })
        return
    end

    local abi = platform.abi
    local platform_id = if abi and abi ~= ""
        then `{platform.os}-{platform.cpu.arch}-{abi}`
        else `{platform.os}-{platform.cpu.arch}`
    local base_prefix = `zune-pkg-{CACHE_SCHEMA_VERSION}-{platform_id}`
    local scoped = if extra_key ~= "" then `{base_prefix}-{extra_key}` else base_prefix

    local key = if #manifests > 0 then `{scoped}-{hashManifests(manifests)}` else scoped
    local restore_keys = if extra_key ~= ""
        then { if #manifests > 0 then `{scoped}-` else scoped, `{base_prefix}-` }
        else { `{base_prefix}-` }

    local label = if #manifests > 0 then `{#manifests} package.luau manifest(s)` else "custom cache-key"
    log(`Prepared zune package cache ({label}):`)
    log(`  path: {cache_pkg_dir}`)
    log(`  key:  {key}`)

    writeGithubOutputs({
        { "enabled", "true" },
        { "path", cache_pkg_dir },
        { "key", key },
        { "restore-keys", table.concat(restore_keys, "\n") },
    })
end

main()
