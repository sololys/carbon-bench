.PHONY: hold verify

hold:
	@echo "[HOLD 0x3C] CARBON 147 hviler pa 0,00 V DC. Kjor 'make verify' for 5-veis paritet + SG48 STA + sluse."

verify:
	python3 -B verify_c147_parity.py
	$(HOME)/.local/bin/sluse .
