# nightshift: the platform that runs cardsharp.
CLUSTER   ?= nightshift
CARDSHARP ?= ../cardsharp
IMAGE     ?= ghcr.io/battlettt/cardsharp:latest
export KUBECONFIG := $(HOME)/.kube/$(CLUSTER)

.PHONY: up image down status load chaos urls lint dashboard

up:          ## build the image, then kind + Argo CD (Terraform); Argo CD syncs everything else from git
	docker build -t $(IMAGE) $(CARDSHARP)   # first, so the compile does not starve a booting cluster
	cd terraform && terraform init -upgrade >/dev/null && terraform apply -auto-approve
	kind load docker-image $(IMAGE) --name $(CLUSTER)
	@echo "Argo CD is syncing the platform; 'make status' to watch."

image:       ## build cardsharp locally and load it into kind (no registry round trip)
	docker build -t $(IMAGE) $(CARDSHARP)
	kind load docker-image $(IMAGE) --name $(CLUSTER)
	-kubectl -n cardsharp rollout restart deploy 2>/dev/null

status:
	kubectl -n argocd get applications
	kubectl get pods -A --field-selector=status.phase!=Succeeded | grep -vE "kube-system|local-path"

load:        ## ramp the gateway until it breaks a threshold
	k6 run loadtest/ingest.js

chaos:       ## kill scorers, the broker and a gateway under load, then audit
	./chaos/run.sh

urls:
	@cd terraform && terraform output urls

dashboard:
	python3 scripts/build_dashboard.py

lint:
	helm lint charts/cardsharp
	helm template cardsharp charts/cardsharp | kubeconform -strict -ignore-missing-schemas -summary
	kubeconform -strict -ignore-missing-schemas -summary platform apps
	cd terraform && terraform fmt -check && terraform init -backend=false >/dev/null && terraform validate

down:
	cd terraform && terraform destroy -auto-approve
