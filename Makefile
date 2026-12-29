###############################################################
############################ Variables ########################
###############################################################

PROJECT_ROOT=$(shell pwd)
MAIN_PACKAGE_SCHEME ?= "openpushhub-kit"
MAIN_LIBRARY_NAME ?= "PushNotificationKit"
HOSTING_BASE_PATH ?= ""

###############################################################
######################### Defaults Cmd ########################
###############################################################

.DEFAULT_GOAL= help

help: ## Quick help
	@echo ""
	@echo "Usage:"
	@echo "    make $(OBJ_COLOR)<target>$(NO_COLOR)"
	@echo ""
	@echo "Target:"
	@grep -h -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "    $(OBJ_COLOR)%-30s$(NO_COLOR) %s\n", $$1, $$2}'
	@echo ""

###############################################################
########################## Mise CLI ###########################
###############################################################

mise_install:
	mise trust -a
	mise install -y

mise_activate: mise_install
	mise activate -C $(ROOT_PROJECT) bash --shims

###############################################################
########################## Mint CLI ###########################
###############################################################

mint_install: mise_install
	mise exec -- mint bootstrap

mint_bootstrap: mint_install

###############################################################
######################### Run Linter ##########################
###############################################################

format: mint_bootstrap
	mise exec -- mint run executor format .

check_format: format
	# git diff --exit-code --name-only "*.swift"
	git diff --exit-code

check_documentation: mint_bootstrap
	mise exec -- mint run executor linting documentation ./Sources\
        --reporter console

check_code: mint_bootstrap
	mise exec -- mint run executor linting code ./Sources\
        --reporter console

###############################################################
########################## Run Build ##########################
###############################################################

build: mint_bootstrap
	mise exec -- mint run executor swift build

build_linux:
	docker run --rm --privileged --interactive --tty --volume "$(PROJECT_ROOT):/src" --workdir "/src" swift:latest swift build

###############################################################
########################## Run tests ##########################
###############################################################

test: mint_bootstrap ## Run test with fastlane
	mise exec -- mint run executor swift test --enable-code-coverage
	mise exec -- mint run executor test report --report-for-type swift ./
	mise exec -- mint run executor coverage swift --verbose

test_linux:
	docker run --rm --privileged --interactive --tty --volume "$(PROJECT_ROOT):/src" --workdir "/src" swift:latest swift test

###############################################################
######################## Documentation ########################
###############################################################

start_documentation_server:
	python3 -m http.server -d public

build_documentation: mint_bootstrap
	mise exec -- mint run executor xcodebuild docc\
		--platform iOS\
		--hosting-base-path "$(HOSTING_BASE_PATH)"\
