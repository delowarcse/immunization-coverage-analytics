RSCRIPT ?= Rscript
ORACLE_PASSWORD ?= LocalSys_2026_pw
APP_PASSWORD ?= LocalApp_2026_pw
ORACLE_IMAGE ?= gvenzl/oracle-free:23-slim-faststart

.PHONY: all generate analyze test report oracle-up oracle oracle-down spss crosscheck clean

all: generate analyze test report

generate:          ## synthetic registry + survey -> data/
	$(RSCRIPT) analysis/run_all.R generate

analyze:           ## R analytics -> outputs/, plus the SPSS input file
	$(RSCRIPT) analysis/run_all.R analyze

test:              ## R unit + integration tests
	$(RSCRIPT) -e 'testthat::test_local(".", reporter = "summary", stop_on_failure = TRUE)'

report:            ## HTML report (needs pandoc >= 2.8)
	$(RSCRIPT) analysis/run_all.R report

oracle-up:         ## start Oracle Database Free with the repository mounted
	mkdir -p data/oracle_log outputs/oracle && chmod 777 data/oracle_log outputs/oracle
	docker run -d --name ora -p 1521:1521 -e ORACLE_PASSWORD=$(ORACLE_PASSWORD) \
	  -v "$(CURDIR)":/workspace $(ORACLE_IMAGE)
	until [ "$$(docker inspect --format '{{.State.Health.Status}}' ora)" = healthy ]; do sleep 5; done

oracle:            ## build the Oracle registry and export extracts (after generate)
	chmod -R a+rX data
	docker exec -e ORACLE_PASSWORD=$(ORACLE_PASSWORD) -e APP_PASSWORD=$(APP_PASSWORD) \
	  -e REPO_DIR=/workspace ora bash /workspace/oracle/build.sh
	$(RSCRIPT) analysis/run_all.R check-oracle

oracle-down:
	docker rm -f ora

spss:              ## run the SPSS syntax in PSPP and compare with R (after analyze)
	mkdir -p outputs/spss
	pspp -o outputs/spss/pspp_output.csv -o outputs/spss/pspp_output.html spss/00_run_all.sps
	$(RSCRIPT) analysis/run_all.R check-spss

clean:
	rm -rf data/landing data/oracle_log outputs/report
