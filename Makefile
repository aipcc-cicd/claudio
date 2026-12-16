#
# Copyright (C) 2025 Red Hat, Inc.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
# http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# SPDX-License-Identifier: Apache-2.0

VERSION ?= dev
CONTAINER_MANAGER ?= podman
SOURCE_COMMIT ?= $(shell git rev-parse HEAD)
SOURCE_URL ?= https://github.com/aipcc-cicd/claudio

# Image configuration
IMAGE_REPO ?= quay.io/aipcc-cicd/claudio
IMAGE_TAG ?= ${VERSION}
IMAGE_NAME ?= $(IMAGE_REPO):$(IMAGE_TAG)
IMAGE_SOURCE_TAG ?= $(IMAGE_TAG)

# Artifact naming
ARTIFACT_NAME ?= claudio

# Claudio skills — ref type (branch, tag, or pr) and ref value.
# Override for development: CS_REF_TYPE=branch CS_REF=main
CS_REF_TYPE  ?= tag
CS_REF  ?= v0.9.1
CS_REPO ?= https://github.com/opendatahub-io/productization-skills.git
# Resolve the remote HEAD SHA for the skills ref so the build cache
# invalidates automatically when the PR/branch gets new commits.
CS_REF_PATH = $(if $(filter pr,$(CS_REF_TYPE)),pull/$(CS_REF)/head,$(if $(filter branch,$(CS_REF_TYPE)),heads/$(CS_REF),tags/$(CS_REF)))
CS_CACHE_KEY ?= $(shell git ls-remote $(CS_REPO) "refs/$(CS_REF_PATH)" "refs/$(CS_REF_PATH)^{}" | tail -1 | cut -f1)
CS_BUILD_ARGS = --build-arg SKILLS_REV=$(CS_CACHE_KEY)
IMAGE_BUILD_ARGS = $(CS_BUILD_ARGS) --build-arg SOURCE_COMMIT=$(SOURCE_COMMIT) --build-arg SOURCE_URL=$(SOURCE_URL)

# Build actions
.PHONY: oci-build oci-save oci-load oci-push-arch oci-manifest-build oci-manifest-push oci-tag oci-push smoke-test

oci-build:
	${CONTAINER_MANAGER} build $(IMAGE_BUILD_ARGS) -t $(IMAGE_NAME) .

oci-save:
	${CONTAINER_MANAGER} save -m -o $(ARTIFACT_NAME).tar $(IMAGE_NAME)

oci-load:
	${CONTAINER_MANAGER} load -i $(ARTIFACT_NAME)-amd64/$(ARTIFACT_NAME)-amd64.tar
	${CONTAINER_MANAGER} load -i $(ARTIFACT_NAME)-arm64/$(ARTIFACT_NAME)-arm64.tar

oci-push-arch:
	${CONTAINER_MANAGER} push $(IMAGE_REPO):$(IMAGE_TAG)-amd64
	${CONTAINER_MANAGER} push $(IMAGE_REPO):$(IMAGE_TAG)-arm64

oci-manifest-build:
	${CONTAINER_MANAGER} manifest rm $(IMAGE_NAME) || true
	${CONTAINER_MANAGER} manifest create $(IMAGE_NAME)
	${CONTAINER_MANAGER} manifest add $(IMAGE_NAME) docker://$(IMAGE_REPO):$(IMAGE_SOURCE_TAG)-amd64
	${CONTAINER_MANAGER} manifest add $(IMAGE_NAME) docker://$(IMAGE_REPO):$(IMAGE_SOURCE_TAG)-arm64

oci-manifest-push:
	${CONTAINER_MANAGER} manifest push $(IMAGE_NAME)

oci-tag:
	${CONTAINER_MANAGER} tag $(IMAGE_REPO):$(IMAGE_SOURCE_TAG) $(IMAGE_NAME)

oci-push:
	${CONTAINER_MANAGER} push $(IMAGE_NAME)

smoke-test:
	@echo "=== Smoke testing $(IMAGE_NAME) ==="
	bash scripts/smoke-test-pi.sh "$(IMAGE_NAME)"
