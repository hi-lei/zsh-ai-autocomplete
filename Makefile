.PHONY: test test-unit test-zle lint

test: lint test-unit test-zle

# Logic that needs no terminal.
test-unit:
	zsh -f test/run.zsh

# Real keys into a real zsh through a pty. Needs python3.
test-zle:
	python3 test/zle_test.py

lint:
	@for file in zsh-ai-autocomplete.zsh zsh-ai-autocomplete.plugin.zsh install.sh lib/*.zsh; do zsh -n $$file || exit 1; done
