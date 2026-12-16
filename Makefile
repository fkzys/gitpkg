.PHONY: install uninstall reinstall install-conf man clean test

PREFIX     = /usr
SYSCONFDIR = /etc
DESTDIR    =
pkgname    = gitpkg

BINDIR       = $(PREFIX)/bin
LIBDIR       = $(PREFIX)/lib/$(pkgname)
SHAREDIR     = $(PREFIX)/share
MANDIR       = $(SHAREDIR)/man
ZSH_COMPDIR  = $(SHAREDIR)/zsh/site-functions
BASH_COMPDIR = $(SHAREDIR)/bash-completion/completions
FISH_COMPDIR = $(SHAREDIR)/fish/vendor_completions.d
CONFDIR      = $(SYSCONFDIR)/$(pkgname)
LICENSEDIR   = $(SHAREDIR)/licenses/$(pkgname)

MANPAGES = man/gitpkg.8 man/gitpkg.conf.5

# Generate groff from markdown; requires pandoc, run locally
man: $(MANPAGES)

man/%.8: man/%.8.md
	pandoc -s -t man -o $@ $<

man/%.5: man/%.5.md
	pandoc -s -t man -o $@ $<

clean:
	rm -f $(MANPAGES)

install:
	install -Dm755 gitpkg $(DESTDIR)$(BINDIR)/gitpkg

	install -Dm644 lib/common.sh  $(DESTDIR)$(LIBDIR)/common.sh
	install -Dm644 lib/sandbox.sh $(DESTDIR)$(LIBDIR)/sandbox.sh
	install -Dm644 lib/package.sh $(DESTDIR)$(LIBDIR)/package.sh

	install -Dm644 completions/_gitpkg \
		$(DESTDIR)$(ZSH_COMPDIR)/_gitpkg
	install -Dm644 completions/gitpkg.bash \
		$(DESTDIR)$(BASH_COMPDIR)/gitpkg
	install -Dm644 completions/gitpkg.fish \
		$(DESTDIR)$(FISH_COMPDIR)/gitpkg.fish

	install -Dm644 man/gitpkg.8 $(DESTDIR)$(MANDIR)/man8/gitpkg.8
	install -Dm644 man/gitpkg.conf.5 $(DESTDIR)$(MANDIR)/man5/gitpkg.conf.5

	install -Dm644 LICENSE $(DESTDIR)$(LICENSEDIR)/LICENSE

	@for f in mirrorlist pkglist collections allowed_signers gitpkg.conf; do \
		if [ ! -f "$(DESTDIR)$(CONFDIR)/$$f" ]; then \
			install -Dm644 "etc/gitpkg/$$f" "$(DESTDIR)$(CONFDIR)/$$f"; \
			echo "Installed default config: $$f"; \
		else \
			echo "Config exists, skipping: $$f"; \
		fi; \
	done

uninstall:
	rm -f  $(DESTDIR)$(BINDIR)/gitpkg
	rm -rf $(DESTDIR)$(LIBDIR)/
	rm -f  $(DESTDIR)$(MANDIR)/man8/gitpkg.8
	rm -f  $(DESTDIR)$(MANDIR)/man5/gitpkg.conf.5
	rm -f  $(DESTDIR)$(ZSH_COMPDIR)/_gitpkg
	rm -f  $(DESTDIR)$(BASH_COMPDIR)/gitpkg
	rm -f  $(DESTDIR)$(FISH_COMPDIR)/gitpkg.fish
	rm -rf $(DESTDIR)$(LICENSEDIR)/
	@echo "Note: $(CONFDIR)/ preserved. Remove manually if needed."

reinstall: uninstall install

install-conf:
	@for f in mirrorlist pkglist collections allowed_signers gitpkg.conf; do \
		install -Dm644 "etc/gitpkg/$$f" "$(DESTDIR)$(CONFDIR)/$$f"; \
	done
	@echo "All configs force-installed."

UNIT_TESTS = \
	tests/test.sh \
	tests/test_common.sh \
	tests/test_package.sh \
	tests/test_commands.sh \
	tests/test_flows.sh \
	tests/test_integration.sh

test:
	@for t in $(UNIT_TESTS); do \
		echo ""; \
		echo "━━━ $$t ━━━"; \
		bash "$$t" || exit 1; \
	done
