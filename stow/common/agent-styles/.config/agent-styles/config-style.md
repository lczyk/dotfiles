## config-file style

applies to `toml`, `yaml`, `json`, `ini`, and friends (`pyproject.toml`, `package.json`, ci workflows, etc.). comment rules apply where `#` comments exist (plain json is just one item per line).

- **multi-item lists stay multiline** one item per line keeps git diffs minimal and makes commenting entries trivial.
- **bare `#` sentinel to lock multiline shape** put a bare `#` (no trailing space -- `pre-commit` rejects trailing whitespace) before the closing bracket on every list, even short ones, so autoformatters don't collapse it and commented-out entries have a stable slot:

    ```toml
    dependencies = [
        "torch",
        "numpy",
        #
    ]
    ```

- **inline `# what-it-is` on opaque codes** align column comments explaining terse tokens a reader would otherwise look up (ruff / flake8 codes, mypy plugins, ci job ids), skipping self-describing names (packages, paths, identifiers):

    ```toml
    select = [
        "E",   # pycodestyle
        "F",   # pyflakes
        "B",   # flake8-bugbear
        "SIM", # flake8-simplify
        # "PL",  # pylint -- enable later
    ]
    ```
