# ════════════════════════════════════════════════════════════════════════════════
# 🩺 DOCTOR - Tool availability, SSoT manifest, and declarative symlinks
# ════════════════════════════════════════════════════════════════════════════════

PACKAGES_FILE ?= $(CURDIR)/.chezmoidata/packages.json

.PHONY: help-doctor doctor

help-doctor: ## Show doctor diagnostic targets
	@printf "\n"
	@printf "$(CYAN)Diagnostics$(NC)\n"
	@printf "$(CYAN)──────────────────────────────────────────────────────────────────────$(NC)\n"
	@printf "  $(GREEN)make doctor$(NC)               Check required tools, SSoT manifest, and symlinks\n"

doctor: ## Check required tools, packages.json, and declarative symlinks
ifndef EMBEDDED
	@printf "\n"
	@printf "$(CYAN)🩺 doctor · rf-dotfiles environment diagnostics$(NC)\n"
	@printf "$(CYAN)──────────────────────────────────────────────────────────────────────$(NC)\n"
endif
	@set -euo pipefail; \
	if [ "$(DRY_RUN)" = "1" ]; then \
		printf "  ▶ [dry-run] check tools (chezmoi, jq, shellcheck, git), packages.json, and symlinks\n"; \
	else \
		ERRORS=0; \
		for tool in chezmoi jq shellcheck git; do \
			if command -v "$$tool" > /dev/null 2>&1; then \
				printf "$(GREEN)  ✓ tool:$(NC) $$tool ($$(command -v "$$tool"))\n"; \
			else \
				printf "$(RED)  ✗ missing required tool:$(NC) $$tool\n"; \
				ERRORS=1; \
			fi; \
		done; \
		if [ -f "$(PACKAGES_FILE)" ]; then \
			printf "$(GREEN)  ✓ manifest:$(NC) $(PACKAGES_FILE)\n"; \
		else \
			printf "$(RED)  ✗ missing manifest:$(NC) $(PACKAGES_FILE)\n"; \
			ERRORS=1; \
		fi; \
		while IFS= read -r sym_path; do \
			sym=$${sym_path#"$(CURDIR)/"}; \
			TARGET=$$(tr -d '\n' < "$$sym_path"); \
			if [ -e "$$TARGET" ]; then \
				printf "$(GREEN)  ✓ symlink:$(NC) $$sym -> $$TARGET\n"; \
			else \
				printf "$(YELLOW)  ⚠ symlink target missing on host:$(NC) $$sym -> $$TARGET\n"; \
			fi; \
		done < <(find "$(CURDIR)" -maxdepth 4 -name 'symlink_*' | sort); \
		if command -v systemctl > /dev/null 2>&1; then \
			DM_SDDM=$$(systemctl is-enabled sddm 2>/dev/null || true); \
			DM_GREETD=$$(systemctl is-enabled greetd 2>/dev/null || true); \
			if [ "$$DM_SDDM" = "enabled" ]; then \
				printf "$(GREEN)  ✓ display manager:$(NC) sddm habilitado\n"; \
			else \
				printf "$(YELLOW)  ⚠ display manager:$(NC) sddm no habilitado ($$DM_SDDM)\n"; \
				if [ -n "$$DM_SDDM" ]; then ERRORS=1; fi; \
			fi; \
			if [ "$$DM_GREETD" = "masked" ]; then \
				printf "$(GREEN)  ✓ display manager:$(NC) greetd enmascarado\n"; \
			else \
				printf "$(RED)  ✗ display manager:$(NC) greetd NO enmascarado ($$DM_GREETD)\n"; \
				ERRORS=1; \
			fi; \
			NIGHT_TIMER=$$(systemctl is-enabled rf-night-shutdown.timer 2>/dev/null || true); \
			if [ "$$NIGHT_TIMER" = "enabled" ]; then \
				printf "$(GREEN)  ✓ apagado nocturno:$(NC) timer 23:45 habilitado\n"; \
			else \
				printf "$(YELLOW)  ⚠ apagado nocturno:$(NC) rf-night-shutdown.timer no habilitado ($$NIGHT_TIMER)\n"; \
			fi; \
			GSR_TIMER=$$(systemctl is-enabled rf-gsr-block.timer 2>/dev/null || true); \
			if [ "$$GSR_TIMER" = "enabled" ]; then \
				printf "$(GREEN)  ✓ bloqueo gsr:$(NC) rf-gsr-block.timer habilitado\n"; \
			else \
				printf "$(YELLOW)  ⚠ bloqueo gsr:$(NC) rf-gsr-block.timer no habilitado ($$GSR_TIMER)\n"; \
			fi; \
			PERF_TIMER=$$(systemctl --user is-enabled rf-perf-guard.timer 2>/dev/null || true); \
			if [ "$$PERF_TIMER" = "enabled" ]; then \
				printf "$(GREEN)  ✓ modo rendimiento:$(NC) guardia térmica habilitada\n"; \
			else \
				printf "$(YELLOW)  ⚠ modo rendimiento:$(NC) rf-perf-guard.timer no habilitado ($$PERF_TIMER)\n"; \
			fi; \
		fi; \
		if [ "$$ERRORS" -ne 0 ]; then \
			exit 1; \
		fi; \
	fi
ifndef EMBEDDED
	@printf "\n$(GREEN)  ✓ done$(NC)\n"
	@printf "\n$(YELLOW)📋 Quick Actions:$(NC)\n"
	@printf "$(DIM)──────────────────────────────────────────────────────────────────────$(NC)\n"
	@printf "  • run full check:       $(BLUE)make check$(NC)\n"
	@printf "  • check git status:     $(BLUE)make git-status$(NC)\n\n"
endif
