# destinations
DESTDIR = $$HOME/.local/bin

# structure of this repo
# LAUNCHAGENTSDIR = LaunchAgents
SRCDIR = src
BUILDDIR = bin


.PHONY: rebuild clean clean-dest install-deps

all: $(BUILDDIR) $(BUILDDIR)/tagimages $(BUILDDIR)/tagimages-schema.json

$(BUILDDIR):
	mkdir -p $(BUILDDIR)

$(BUILDDIR)/tagimages: src/tagimages.zsh
	cp -f $< $@
	chmod a+rx $@

$(BUILDDIR)/tagimages-schema.json: src/tagimages-schema.json
	cp -f $< $@
	chmod a+rx $@


rebuild: clean all

clean:
	rm -rf $(BUILDDIR)

uninstall:
	rm $(DESTDIR)/tagimages-schema.json
	rm $(DESTDIR)/tagimages

$(DESTDIR):
	mkdir -p $(DESTDIR)

install: all $(DESTDIR) install-deps
	install $(BUILDDIR)/* $(DESTDIR)

install-deps:
	@brew install --quiet exiftool
