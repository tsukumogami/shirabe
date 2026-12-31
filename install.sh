#!/bin/sh
# shirabe installer
# Downloads and installs a shirabe release from GitHub: the newest one, or the
# one --version names.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/tsukumogami/shirabe/main/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/tsukumogami/shirabe/main/install.sh | sh -s -- --version=0.80.0
#
# Options:
#   --version=<version>  Install this release, with or without a leading v
#   --no-modify-path     Skip adding shirabe to PATH in shell config files
#   Any other argument is refused before anything is downloaded.
#
# Environment variables:
#   INSTALL_DIR   Override install directory (default: ~/.shirabe/bin)

main() {
    set -eu

    MODIFY_PATH=true
    VERSION=""
    for arg in "$@"; do
        case "$arg" in
            --no-modify-path) MODIFY_PATH=false ;;
            --version=*)
                VERSION="${arg#--version=}"
                VERSION="${VERSION#v}"
                case "$VERSION" in
                    [!0-9]*|*[!0-9A-Za-z.+-]*|"")
                        printf "Error: not a version: '%s'. Write it like --version=0.80.0\n" "${arg#--version=}" >&2
                        exit 2
                        ;;
                esac
                ;;
            --version)
                printf "Error: --version takes its value after an equals sign, like --version=0.80.0\n" >&2
                exit 2
                ;;
            *)
                printf "Error: unknown argument: %s\n" "$arg" >&2
                printf "The options are --version=<version> and --no-modify-path.\n" >&2
                exit 2
                ;;
        esac
    done

    RELEASES_URL="https://github.com/tsukumogami/shirabe/releases"
    INSTALL_DIR="${INSTALL_DIR:-$HOME/.shirabe/bin}"
    SHIRABE_HOME="${INSTALL_DIR%/bin}"
    ENV_FILE="$SHIRABE_HOME/env"

    # Detect OS
    OS=$(uname -s | tr '[:upper:]' '[:lower:]')
    case "$OS" in
        linux|darwin) ;;
        *)
            printf "Unsupported OS: %s\n" "$OS" >&2
            exit 1
            ;;
    esac

    # Detect architecture
    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64|amd64) ARCH="amd64" ;;
        aarch64|arm64) ARCH="arm64" ;;
        *)
            printf "Unsupported architecture: %s\n" "$ARCH" >&2
            exit 1
            ;;
    esac

    printf "Detected platform: %s-%s\n" "$OS" "$ARCH"

    # releases/latest/download/ leads to the newest release's files with no
    # call to GitHub's API, which allows few requests without a token.
    if [ -n "$VERSION" ]; then
        RELEASE="shirabe v$VERSION"
        FILES_URL="$RELEASES_URL/download/v$VERSION"
    else
        RELEASE="the newest release of shirabe"
        FILES_URL="$RELEASES_URL/latest/download"
    fi
    printf "Installing %s\n" "$RELEASE"

    # The download folder sits in the install folder, so the program can be
    # started there even where /tmp doesn't allow it, and the move at the end
    # stays on one disk.
    mkdir -p "$INSTALL_DIR"
    TEMP_DIR=$(mktemp -d "$INSTALL_DIR/.install.XXXXXX")
    trap 'rm -rf "$TEMP_DIR"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 141' PIPE
    trap 'exit 143' TERM

    # download <file of the release> <where to put it>
    download() {
        printf "Downloading %s...\n" "$1"
        if ! curl -fsSL -o "$2" "$FILES_URL/$1"; then
            printf "Error: could not download %s of %s. Nothing was installed.\n" "$1" "$RELEASE" >&2
            exit 1
        fi
    }

    BINARY_NAME="shirabe-${OS}-${ARCH}"
    download "$BINARY_NAME" "$TEMP_DIR/shirabe"
    download checksums.txt "$TEMP_DIR/checksums.txt"

    # Verify checksum
    printf "Verifying checksum...\n"
    EXPECTED=$(grep "${BINARY_NAME}$" "$TEMP_DIR/checksums.txt" | awk '{print $1}')
    if [ -z "$EXPECTED" ]; then
        printf "Error: could not find checksum for %s. Nothing was installed.\n" "$BINARY_NAME" >&2
        exit 1
    fi

    MATCHES=true
    if command -v sha256sum >/dev/null 2>&1; then
        printf "%s  %s/shirabe\n" "$EXPECTED" "$TEMP_DIR" | sha256sum -c - >/dev/null 2>&1 || MATCHES=false
    elif command -v shasum >/dev/null 2>&1; then
        printf "%s  %s/shirabe\n" "$EXPECTED" "$TEMP_DIR" | shasum -a 256 -c - >/dev/null 2>&1 || MATCHES=false
    else
        printf "Warning: could not verify checksum (sha256sum/shasum not found)\n" >&2
    fi
    if [ "$MATCHES" = false ]; then
        printf "Error: the checksum of %s doesn't match. Nothing was installed.\n" "$BINARY_NAME" >&2
        if [ -z "$VERSION" ]; then
            printf "A release may have come out during the download. Run the script again.\n" >&2
        fi
        exit 1
    fi

    # Ask the program for its version before it goes into place. Its first
    # line is "shirabe v<version>". A program built for a newer system can fail
    # with exit 1 before it starts, so an error with no version stops the
    # install, and so does 126 and up: not started, or ended by a signal. A
    # version that came with any other error isn't used. </dev/null keeps the
    # program from waiting for input, or taking what follows this script on
    # stdin.
    chmod +x "$TEMP_DIR/shirabe"
    STATUS=0
    REPORTED=$("$TEMP_DIR/shirabe" --version 2>"$TEMP_DIR/errors" </dev/null) || STATUS=$?
    REPORTED=$(printf "%s\n" "$REPORTED" | sed -n '1s/^shirabe v\{0,1\}\([0-9][0-9A-Za-z.+-]*\)$/\1/p')
    if [ "$STATUS" -ge 126 ] || { [ "$STATUS" -ne 0 ] && [ -z "$REPORTED" ]; }; then
        cat "$TEMP_DIR/errors" >&2
        printf "Error: %s can't run on this machine (exit %s). Nothing was installed.\n" "$BINARY_NAME" "$STATUS" >&2
        exit 1
    fi
    [ "$STATUS" -eq 0 ] || REPORTED=""
    if [ -n "$VERSION" ] && [ -n "$REPORTED" ] && [ "$REPORTED" != "$VERSION" ]; then
        printf "Error: asked for shirabe v%s, but the program reports v%s. Nothing was installed.\n" "$VERSION" "$REPORTED" >&2
        exit 1
    fi

    # Install
    mv "$TEMP_DIR/shirabe" "$INSTALL_DIR/shirabe"

    if [ -n "$REPORTED" ]; then
        printf "\nshirabe v%s installed to %s/shirabe\n" "$REPORTED" "$INSTALL_DIR"
    else
        printf "\nInstalled %s to %s/shirabe, but its version couldn't be read.\n" "$RELEASE" "$INSTALL_DIR"
    fi

    # Create env file with PATH export. The program is in place by now, so a
    # file that can't be written is no reason to end with an error.
    if ! cat > "$ENV_FILE" << ENVEOF
# shirabe shell configuration
export PATH="${INSTALL_DIR}:\$PATH"
ENVEOF
    then
        printf "\nCould not write %s. Add this to your shell config:\n\n" "$ENV_FILE"
        printf "  export PATH=\"%s:\$PATH\"\n\n" "$INSTALL_DIR"
        exit 0
    fi

    # Configure shell if requested
    if [ "$MODIFY_PATH" = true ]; then
        # Containers and some CI jobs don't set SHELL.
        SHELL_NAME="${SHELL:-}"
        SHELL_NAME="${SHELL_NAME##*/}"

        # Helper function to add source line to a config file (idempotent)
        add_to_config() {
            local config_file="$1"
            local source_line=". \"$ENV_FILE\""

            if [ -f "$config_file" ] && grep -qF "$ENV_FILE" "$config_file" 2>/dev/null; then
                printf "  Already configured: %s\n" "$config_file"
                return 0
            fi

            if {
                echo ""
                echo "# shirabe"
                echo "$source_line"
            } >> "$config_file"; then
                printf "  Configured: %s\n" "$config_file"
            else
                printf "  Could not write %s. Add this line to it:\n    %s\n" "$config_file" "$source_line"
            fi
        }

        case "$SHELL_NAME" in
            bash)
                printf "Configuring bash...\n"
                if [ -f "$HOME/.bashrc" ]; then
                    add_to_config "$HOME/.bashrc"
                fi
                if [ -f "$HOME/.bash_profile" ]; then
                    add_to_config "$HOME/.bash_profile"
                elif [ -f "$HOME/.profile" ]; then
                    add_to_config "$HOME/.profile"
                else
                    add_to_config "$HOME/.bash_profile"
                fi
                ;;
            zsh)
                printf "Configuring zsh...\n"
                add_to_config "$HOME/.zshenv"
                ;;
            *)
                if [ -n "$SHELL_NAME" ]; then
                    printf "Unknown shell: %s\n" "$SHELL_NAME"
                else
                    printf "SHELL isn't set, so no shell config was changed.\n"
                fi
                printf "Add this to your shell config:\n\n"
                printf "  . \"%s\"\n\n" "$ENV_FILE"
                ;;
        esac

        if [ "$SHELL_NAME" = "bash" ] || [ "$SHELL_NAME" = "zsh" ]; then
            printf "\nTo use shirabe now, run:\n"
            printf "  . \"%s\"\n" "$ENV_FILE"
        fi
    else
        printf "\nTo add shirabe to your PATH, add this to your shell config:\n"
        printf "  . \"%s\"\n" "$ENV_FILE"
    fi
}

main "$@"
