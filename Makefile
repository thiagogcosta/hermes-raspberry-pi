.PHONY: help bump_patch bump_minor bump_major

help:
	@echo "Alvos disponíveis:"
	@echo "  make bump_patch   0.1.0 -> 0.1.1"
	@echo "  make bump_minor   0.1.0 -> 0.2.0"
	@echo "  make bump_major   0.1.0 -> 1.0.0"

bump_patch:
	bumpversion patch

bump_minor:
	bumpversion minor

bump_major:
	bumpversion major
