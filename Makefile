EMACS ?= emacs
BATCH = $(EMACS) -Q --batch
TEST_DEPS_DIR ?= .test-deps
PACKAGE_USER_DIR ?= $(abspath $(TEST_DEPS_DIR)/elpa)
LOAD_PATH = -L .
ARCHIVES = --eval "(setq package-user-dir \"$(PACKAGE_USER_DIR)\")" \
           --eval "(require 'package)" \
           --eval "(add-to-list 'package-archives '(\"melpa\" . \"https://melpa.org/packages/\") t)" \
           --eval "(package-initialize)"

EL_FILES = android-cli.el \
           android-cli-avd.el \
           android-cli-sdk.el \
           android-cli-docs.el \
           android-cli-create.el \
           android-cli-analyze.el \
           android-cli-device.el \
           android-cli-profiler.el \
           android-cli-signals.el \
           android-cli-studio.el

.PHONY: help install-deps lint build test clean

help:
	@echo "Targets:"
	@echo "  install-deps  - Install package-lint"
	@echo "  lint          - Run package-lint, checkdoc, and check-parens"
	@echo "  build         - Byte-compile android-cli modules"
	@echo "  test          - Run android-cli ERT tests"
	@echo "  clean         - Remove .elc files"

install-deps:
	$(BATCH) $(ARCHIVES) \
	  --eval "(package-refresh-contents)" \
	  --eval "(package-install 'package-lint)"

lint:
	$(BATCH) $(ARCHIVES) $(LOAD_PATH) \
	  --eval "(when (require 'package-lint nil t) (package-lint-batch-and-exit))" \
	  android-cli.el
	@for f in $(EL_FILES); do \
	  $(BATCH) $(LOAD_PATH) \
	    --eval "(checkdoc-file \"$$f\")" \
	    --eval "(with-temp-buffer (insert-file-contents \"$$f\") (emacs-lisp-mode) (check-parens))"; \
	done

build:
	$(BATCH) $(ARCHIVES) $(LOAD_PATH) \
	  --eval "(setq byte-compile-error-on-warn t)" \
	  -f batch-byte-compile $(EL_FILES)

test:
	$(BATCH) $(ARCHIVES) $(LOAD_PATH) \
	  -l android-cli.el \
	  -l android-cli-avd.el \
	  -l android-cli-sdk.el \
	  -l android-cli-docs.el \
	  -l android-cli-create.el \
	  -l android-cli-analyze.el \
	  -l android-cli-device.el \
	  -l android-cli-profiler.el \
	  -l android-cli-signals.el \
	  -l android-cli-studio.el \
	  -l android-cli-tests.el \
	  -f ert-run-tests-batch-and-exit

clean:
	rm -f *.elc
