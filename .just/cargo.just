# @template/.just/cargo.just

# Variables.

# Windows.
llvm_var := 'llvmArm64'
llvm_path := '%ProgramFiles(x86)%\Microsoft Visual Studio\18\BuildTools\VC\Tools\Llvm\ARM64\bin'
windows_kits := '%ProgramFiles(x86)%\Windows Kits\10\bin\10.0.28000.0\arm64'

# Cargo tools required for all Rust projects.
required_cargo_tools := ['cargo-clean-all', 'cargo-deny', 'cargo-update', 'just', 'tomli', 'typos-cli']
# Notes:
# - `.just/_main.just` defines the additional Cargo tools of this project.
# - In `_main.just`, add `just install_cargo_tools <tool>` in the `setup` recipe.

# API token for `crates.io`.
#
# Note: Run `cargo login` to create it.
crates_io_token := trim(replace(shell('tomli query \
	--filepath ' + env('CARGO_HOME') + '/credentials.toml \
	registry.token \
	2>/dev/null \
	|| echo ""'), '"', ''))

# User-Agent for `crates.io`, required for API requests.
crates_io_user_agent := 'cargo-just (+https://github.com/' + owner + '/' + repo + ')'

rust_installed_version() := `RUSTUP_AUTO_INSTALL=0 rustc +stable --version | cut -d ' ' -f 2`
rust_toolchain_version() := `tomli query --filepath rust-toolchain.toml toolchain.channel 2>/dev/null | tr -d '" ' || true`
rust_available_version() := `rustup check 2>/dev/null | grep '^stable-' | grep -o '[0-9]*\.[0-9]*\.[0-9]*' | tail -n 1 || true`

# pr_cargo.
# Name of the branch for the Cargo.lock bump PR.
bump_branch := 'bump-cargo'

# Title of the PR.
bump_title := 'Bump Cargo dependencies'

# `true` if `publish` is `true` in `Cargo.toml` (also in a workspace).
cargo_is_publishable := if trim(shell('tomli query --filepath Cargo.toml workspace.package.publish 2>/dev/null || tomli query --filepath Cargo.toml package.publish 2>/dev/null || echo false')) == 'true' { 'true' } else { 'false' }

# `true` if `include` sets the package files in `Cargo.toml` (also in a workspace).
cargo_has_include := if trim(shell('tomli query --filepath Cargo.toml workspace.package.include 2>/dev/null || tomli query --filepath Cargo.toml package.include 2>/dev/null || echo false')) =~ 'Cargo' { 'true' } else { 'false' }

# Use rare variables to stop `just-lsp` warnings
[group('Cargo')]
[private]
_cargo_unused:
	echo {{ llvm_path }}

# Install Cargo tools
[env("GITHUB_TOKEN", github_token)]
[group('Cargo')]
[no-exit-message]
[script]
install_cargo_tools *tools:
	echo {{ title(['Install Cargo tools with', BOLD + 'cargo-binstall']) }}

	# Install `cargo-binstall` first.
	if ! command -v cargo-binstall >/dev/null 2>&1; then
		echo {{ BLUE }}Install {{ GREEN }}cargo-binstall{{ NORMAL }};
		cargo install --locked cargo-binstall;
	fi

	echo {{ note(['Required:  ', GREEN + required_cargo_tools]) }}
	{{ if tools { echo(info(['Additional:', BOLD + join_list(tools)])) } }}

	cargo-binstall --log-level warn --locked --no-confirm --disable-telemetry \
		{{ join_list(required_cargo_tools) }} \
		{{ if tools { join_list(tools) } }} \
		&& echo {{ done('') }} \
		|| echo {{ error(['Could not install', BOLD + join_list(tools)]) }}

# List installed Cargo tools
[group('Cargo')]
list_cargo_tools:
	echo {{ title('Installed Cargo tools') + GREEN }}
	cargo-binstall --list

	echo {{ BLUE }}
	cargo-binstall --prune

# Update Rust
[group('Cargo')]
update_rust:
	echo {{ title('Update Rust') }}

	echo {{ dim(['rustup', BOLD + 'self update']) }}
	rustup --quiet self update >/dev/null

	echo {{ dim(['rustup', BOLD + 'update']) }}
	rustup --quiet update stable  >/dev/null

	echo {{ dim(['Add', BOLD + 'rust-analyzer']) }}
	rustup --quiet component add rust-analyzer

	echo {{ info(shell('rustc --version')) }}

	echo {{ done('') }}

# Update Cargo tools
[arg('help', long='help', flag)]
[arg('quiet', long='quiet', flag, help='Quiet mode')]
[arg('no_cooldown', long='no-cooldown', flag, help='No cooldown for updates')]
[group('Cargo')]
update_cargo_tools no_cooldown quiet help:
	echo {{ title('Update Cargo tools') }}
	{{ if no_cooldown { echo(warning('No cooldown period')) } }}
	{{ if !no_cooldown { echo(dim(['Cooldown:', GREEN + BOLD + '7', GREEN + 'days'])) } }}
	{{ if help { 'just --usage update_cargo_tools && exit 0' } }}

	cargo install-update --all --git --locked \
		{{ if !no_cooldown { '--cooldown 7d' } }} \
		{{ if quiet { '--quiet' } }}

	just list_cargo_tools

	just check_cargo_native

	echo {{ done('') }}

# Check if the installed Cargo tools are native
[group('Cargo')]
[no-exit-message]
[script]
check_cargo_native: check_command_jq
	echo {{ title(['Check for', BOLD + 'native', 'Cargo tools']) }}

	# `cargo-binstall` stores its targets in a separate file.
	tools=$(jq -rn --arg arch '{{ arch() }}' \
		--slurpfile cargo "$CARGO_HOME/.crates2.json" \
		--slurpfile binstall "$CARGO_HOME/binstall/crates-v1.json" '
		($binstall | map({(.name): .target}) | add // {}) as $targets
		| $cargo[0].installs | to_entries[]
		| (.key | split(" ")[0]) as $name
		| (.value.target // $targets[$name] // "unknown") as $target
		| select($target | startswith($arch + "-") or startswith("universal-") | not)
		| "\($name) \($target)"') || exit 1

	if [ -n "$tools" ]; then
		echo {{ warning(['These Cargo tools are not native', BOLD + arch(), ':', RED + '$tools']) }}
	else
		echo {{ note(['All Cargo tools are native', GREEN + arch()]) }}
	fi

# Update Cargo.lock without bumping dependencies
[group('Cargo')]
lock_cargo:
	echo {{ title(['Update', GREEN + ' Cargo.lock']) }}

	cargo update --offline --workspace --verbose

	echo {{ done('') }}

# Bump all Cargo.lock dependencies
[group('Cargo')]
bump_cargo:
	echo {{ title(['Bump all dependencies in', BOLD + 'Cargo.lock']) }}

	cargo update --verbose

	just check_deny

	echo {{ done('') }}

# Bump Cargo.lock on a new branch, create a PR, and merge
[group('Cargo')]
[no-exit-message]
[script]
pr_cargo branch=bump_branch: check_command_gh
	echo {{ title(['Create a', BOLD + bump_title, ' pull request on', YELLOW + ' ' + branch]) }}

	just check_pr_branch '{{ branch }}';

	# New version in `Cargo.toml`, if bumped.
	version="$(git diff -U0 HEAD -- Cargo.toml | sed -nE 's/^\+version = "(.+)"$/\1/p' | head -n 1)";

	# Modified files with this version bump.
	files='';
	if [ -n "$version" ]; then
		echo {{ info(['Version bumped to', GREEN + BOLD + '$version']) }};
		for file in $(git ls-files --modified); do
			if git diff -U0 HEAD -- "$file" | grep -qxF "+version = \"$version\""; then
				echo {{ dim(GREEN + '$file') }};
				files="$files $file";
			fi;
		done;
	fi

	just lock_cargo

	echo {{ dim(['cargo', BOLD + 'update']) }};
	if ! output="$(CARGO_TERM_COLOR=never cargo update 2>&1)"; then
		echo "$output" >&2;
		echo {{ error(['Could not run', BOLD + 'cargo update']) }};
		exit 1;
	fi

	if [ -z "$version" ] && git diff --quiet -- Cargo.lock; then
		echo {{ warning('No crates to bump') }};
		exit 0;
	fi

	# Crates changed in `Cargo.lock` since `HEAD`.
	# Note: `cargo update` output is empty if the crates were already bumped.
	crates="$({ git show HEAD:Cargo.lock 2>/dev/null | sed 's/^/-/'; sed 's/^/+/' Cargo.lock; } | awk '
		# Keep registry and git crates only.
		function flush() {
			if (name != "" && source != "") {
				if (side == "-") old[name " " version] = 1;
				else new[name " " version] = 1;
			}
			name = ""; version = ""; source = "";
		}
		substr($0, 1, 1) != side { flush() }
		{ side = substr($0, 1, 1); line = substr($0, 2) }
		line ~ /^\[\[package\]\]/ { flush(); next }
		line ~ /^name = / { split(line, a, "\""); name = a[2]; next }
		line ~ /^version = / { split(line, a, "\""); version = a[2]; next }
		line ~ /^source = / { source = 1; next }
		END {
			flush();
			for (k in old) if (!(k in new)) { split(k, p, " "); rem[p[1]] = p[2]; nrem[p[1]]++ }
			for (k in new) if (!(k in old)) { split(k, p, " "); add[p[1]] = p[2]; nadd[p[1]]++ }
			for (n in rem) {
				if (nrem[n] == 1 && nadd[n] == 1) printf "- Update `%s` v%s -> v%s\n", n, rem[n], add[n];
				else for (k in old) if (!(k in new)) { split(k, p, " "); if (p[1] == n) printf "- Remove `%s` v%s\n", n, p[2] }
			}
			for (n in add) {
				if (nrem[n] == 1 && nadd[n] == 1) continue;
				for (k in new) if (!(k in old)) { split(k, p, " "); if (p[1] == n) printf "- Add `%s` v%s\n", n, p[2] }
			}
		}' | sort -k 3)";

	echo {{ info('Bumped crates:') }};
	echo "$crates" | while IFS= read -r crate; do
		echo {{ dim(GREEN + '$crate') }};
	done

	if ! just check_deny; then
		echo {{ error(['Fix', BOLD + 'cargo deny', 'or restore', BOLD + 'Cargo.lock']) }};
		exit 1;
	fi

	pr_title='{{ bump_title }}';
	body='';
	if [ -n "$version" ]; then
		pr_title="Bump version to $version and Cargo dependencies";
		body="$(printf 'Bump the version to `%s` in these files:\n\n' "$version"; printf -- '- `%s`\n' $files)";
	fi
	if [ -n "$crates" ]; then
		# Blank line after the version list.
		sep="${body:+\\n\\n}";
		body="$body$(printf "$sep"'Bump these crates in `Cargo.lock`:\n\n%s\n' "$crates")";
	fi

	just create_pr '{{ branch }}' "$pr_title" "$body" Cargo.lock $files

# Check the crate for publication in crates.io
[group('Cargo')]
[no-exit-message]
[script]
publish_check:
	echo {{ title(['Check this crate for publication in', BOLD + 'crates.io']) }}

	echo {{ dim('Cargo.toml: package.publish = true') }}
	if [ "{{ cargo_is_publishable }}" = "false" ]; then
		echo {{ error([BOLD + 'package.publish = true', 'is not set in', BOLD + 'Cargo.toml']) }};
		exit 1;
	fi

	echo {{ dim('Cargo.toml: package.include = [...]') }}
	if [ "{{ cargo_has_include }}" = "false" ]; then
		echo {{ error([BOLD + 'package.include', 'is not set in', BOLD + 'Cargo.toml']) }};
		exit 1;
	fi

	echo {{ info(['List', YELLOW + 'non-standard', 'files that might be included']) + RED }}
	cargo package --list --allow-dirty |
		grep -vE '^(Cargo\.toml(\.orig)?|Cargo\.lock|\.cargo_vcs_info\.json|src/.*|LICENSE.*|README.*|[a-z]*\.svg)$'

	echo {{ info(['Run a ', GREEN + 'dry-run', 'of', YELLOW + 'cargo publish']) }}
	cargo publish --dry-run --all-features --workspace --locked --allow-dirty

	echo {{ done('') }}

# Publish the crate to crates.io
[group('Cargo')]
publish: publish_check
	echo {{ title(['Publish to', BOLD + 'crates.io']) }}

	just check_tag {{ tag }}
	cargo publish

	echo {{ done('') }}

# Run the Git pre-commit hook for Cargo
[group('Cargo')]
[no-exit-message]
[private]
precommit_cargo:
	# Check if `Cargo.toml` and `Cargo.lock` are in sync.
	if ! cargo metadata --frozen --format-version 1 --quiet >/dev/null 2>&1; then \
		echo "Cargo.lock is not in sync with Cargo.toml: run 'just lock_cargo'" >&2 && exit 1; \
	fi

	# Check if the Rust code is formatted.
	if ! cargo fmt --all --check --quiet >/dev/null 2>&1; then \
		echo "Rust code is not formatted: run 'just format'" >&2 && exit 1; \
	fi

# Return the MSRV for this repo and its crates
[group('Cargo')]
check_msrv:
	echo {{ title(['Get the', BOLD + 'Minimum Supported Rust Version']) }}

	echo {{ YELLOW }}MSRV:{{ GREEN + BOLD }} \
		`cargo metadata --frozen --format-version 1 | jq -r '\
			[.packages[].rust_version | select(. != null)] \
			| map(split(".") | map(tonumber)) \
			| max \
			| map(tostring) \
			| join(".")'`

	echo {{ NORMAL + CYAN }}Required by these crates:{{ YELLOW }}
	cargo metadata --frozen --format-version 1 | jq -r '\
		[.packages[] | select(.rust_version != null) | {name, version, rust_version}] \
		| map(. + {parts: (.rust_version | split(".") \
		| map(tonumber))}) \
		| max_by(.parts) as $max \
		| map(select(.parts == $max.parts)) \
		| .[] \
		| "\(.name) v\(.version) msrv:\(.rust_version)" \
		' \
	| column -t

# Create a minisign key pair
[group('Cargo')]
[no-exit-message]
create_minisign_keys:
	echo {{ title(['Create a', BOLD + 'Minisign', 'key pair']) }}

	minisign -G -p signing.pub -s signing.key

	echo {{ done('') }}

# Check if `curl` is available
[group('Cargo')]
[no-exit-message]
[private]
check_command_curl:
	just check_command curl --brew='curl' --winget='cURL.cURL'

# Check the security settings for `crate`
[group('Cargo')]
[no-exit-message]
[script]
check_crate_security crate=repo: check_command_curl check_command_jq
	echo {{ title(['Check', BOLD + 'crates.io', 'security settings for', BOLD + crate]) }}

	crate_json=$(curl --silent --fail --user-agent "{{ crates_io_user_agent }}" \
		"https://crates.io/api/v1/crates/{{ crate }}") ||
		{ echo {{ error(['Crate is not published on', BOLD + 'crates.io']) }};
		exit 1;}

	if [ "$(printf '%s' "$crate_json" | jq -r '.crate.trustpub_only')" = "true" ]; then
		echo {{ info(['Trusted publishing is', GREEN + 'enabled']) }};
	else
		echo {{ error('Trusted publishing is not enabled') }};
		exit 1;
	fi

	if [ "{{ crates_io_token }}" = "" ]; then
		echo {{ error(['Not logged in to the', BOLD + 'crates.io', 'registry']) }};
		echo {{ info(['Run', MAGENTA + 'cargo login']) }};
		exit 1;
	fi

	curl --silent --fail --user-agent "{{ crates_io_user_agent }}" \
		--header "Authorization: {{ crates_io_token }}" \
		"https://crates.io/api/v1/trusted_publishing/github_configs?crate={{ crate }}" |
			jq -r '.github_configs[] | "Repository:  \(.repository_owner)/\(.repository_name)\nWorkflow:    \(.workflow_filename)\nEnvironment: \(.environment // "any")\n"'

	echo {{ done('') }}

# Show the crates that depend on `crate`
[group('Cargo')]
[no-exit-message]
[script]
deps crate:
	# Note: Runs once for each version of `crate`.

	tree="cargo tree --target all --all-features --workspace"

	case "{{ crate }}" in
		*@*) $tree --invert "{{ crate }}"; exit ;;
	esac

	# List each version of the crate once.
	versions=$($tree --prefix none --format '{p}' --quiet |
		grep "^{{ crate }} v" | cut -d ' ' -f 2 | sort -u)

	if [ -z "$versions" ]; then
		echo {{ error(['Crate', BOLD + crate, 'not found in the dependency tree']) }}
		exit 1
	fi

	for version in $versions; do
		$tree --invert "{{ crate }}@${version#v}"
		echo
	done

# Show crates with multiple versions
[group('Cargo')]
[no-exit-message]
deps_dupe:
	echo {{ title('Show duplicate crates with multiple versions') }}
	cargo tree --target all --all-features --workspace --duplicates --quiet

# Check for Visual Studio Build Tools
[group('Cargo')]
[no-exit-message]
[script]
[windows]
check_build_tools: check_command_bash
	echo {{ title(['Check for Visual Studio', BOLD + 'Build Tools']) }}

	error='';

	just test_var {{ llvm_var }}
	echo {{ info('LLVM environment variable set') }}
	echo {{ dim(['Name:', GREEN + llvm_var]) }}
	echo {{ dim(['Value:', GREEN + env(llvm_var)]) }}

	if [ ! -d "${{ llvm_var }}" ]; then
		echo {{ error(['LLVM directory not found:', RED + env(llvm_var)]) }};
		error='1';
	fi

	if [ -f "{{ env(llvm_var) }}/lld-link.exe" ]; then
		echo {{ info(['Found', GREEN + 'lld-link']) }}
		echo {{ dim(['lld-link version:', GREEN + shell('"' + env(llvm_var) + '/lld-link.exe" --version')]) }};
	else
		echo {{ error(['lld-link.exe not found in:', RED + env(llvm_var)]) }};
		error='1';
	fi

	signtool=$(command -v signtool || true);
	if [ -f "$signtool" ]; then
		echo {{ info(['Found', GREEN + 'signtool']) }}
		echo {{ dim(['signtool path:', GREEN + which('signtool')]) }};
	else
		echo {{ error('signtool not found') }};
		echo {{ note(['PATH should contain', MAGENTA + windows_kits]) }};
		error='1';
	fi

	if [[ "{{ env('PATH') }}" =~ "{{ env(llvm_var) }}" ]]; then
		echo {{ info(['PATH contains the variable', GREEN + llvm_var]) }};
	else
		echo {{ error(['PATH does not contain the variable', RED + llvm_var]) }};
		error='1';
	fi

	echo {{ done('') }};
	exit $error;

# Check the Rust version in `rust-toolchain.toml`
[group('Cargo')]
[no-exit-message]
[script]
check_toolchain:
	echo {{ title(['Check Rust version in', BOLD + 'rust-toolchain.toml']) }}

	rust_installed_version='{{ rust_installed_version() }}'
	rust_toolchain_version='{{ rust_toolchain_version() }}'
	rust_available_version='{{ rust_available_version() }}'

	echo {{ info(['Installed:', BOLD + '$rust_installed_version']) }}
	echo {{ info(['Toolchain:', BOLD + '$rust_toolchain_version']) }}
	echo {{ info(['Available:', BOLD + '$rust_available_version']) }}

	error=0

	if [ ! -f 'rust-toolchain.toml' ]; then
		echo {{ error(['File not found:', RED + 'rust-toolchain.toml']) }}
		error=1;
	fi

	if [ "$rust_installed_version" != "$rust_available_version" ]; then
		echo {{ error(['Installed version differs from the available version']) }};
		error=1;
	fi

	if [ "$rust_toolchain_version" != "$rust_available_version" ]; then
		echo {{ error(['Toolchain version differs from the available version']) }};
		error=1;
	fi

	if [ "$error" = 0 ]; then
		echo {{ done('') }}
	fi

	exit $error

# Create or update `rust-toolchain.toml` with the installed Rust version
[group('Cargo')]
[no-exit-message]
[script]
update_toolchain:
	echo {{ title(['Update Rust version in', BOLD + 'rust-toolchain.toml']) }}

	if [ ! -f 'rust-toolchain.toml' ]; then
		touch 'rust-toolchain.toml'
		echo {{ info(['Created', BOLD + 'rust-toolchain.toml']) }}
	fi

	rust_installed_version='{{ rust_installed_version() }}'
	rust_toolchain_version='{{ rust_toolchain_version() }}'
	rust_available_version='{{ rust_available_version() }}'

	if [ "$rust_toolchain_version" != "$rust_installed_version" ]; then
		tomli set --filepath 'rust-toolchain.toml' --type str --in-place toolchain.channel "$rust_installed_version"
		echo {{ info(['Updated toolchain to', BOLD + '$rust_installed_version']) }}
	fi

	if [ "$rust_installed_version" != "$rust_available_version" ]; then
		echo {{ warning(['Newer Rust is available']) }}
		echo {{ note(['Run', BOLD + 'just update_rust', NORMAL + CYAN + 'and', BOLD + 'just update_toolchain']) }}
	fi

	echo {{ done('') }}
