.PHONY: hold verify

hold:
	@echo "[HOLD 0x3C] CARBON 143 hviler pa 0,00 V DC. Kjor 'make verify' for 5-veis paritet + sluse."

verify:
	python3 -B verify_c143_parity.py
	$(HOME)/.local/bin/sluse .
