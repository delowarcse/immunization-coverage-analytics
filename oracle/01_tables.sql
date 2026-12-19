-- =============================================================================
-- 01_tables.sql  -  run as IMMREG
--
-- Reference data, external tables over the landing extracts, the core
-- registry model, data quality tables and the coverage tables.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON

-- ---------------------------------------------------------------------------
-- external tables (ORACLE_LOADER). Every column lands as text; typing and
-- validation happen in PL/SQL so that bad values are classified, not lost.
-- ---------------------------------------------------------------------------
CREATE TABLE ext_children (
  child_id              VARCHAR2(20),
  dob                   VARCHAR2(20),
  sex                   VARCHAR2(5),
  deceased_date         VARCHAR2(20),
  out_of_province_date  VARCHAR2(20)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_landing
  ACCESS PARAMETERS (
    RECORDS DELIMITED BY NEWLINE SKIP 1
    BADFILE imm_log:'children.bad' LOGFILE imm_log:'children.log'
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
    MISSING FIELD VALUES ARE NULL
  )
  LOCATION ('registry_children.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_residence (
  child_id    VARCHAR2(20),
  area_code   VARCHAR2(10),
  valid_from  VARCHAR2(20),
  valid_to    VARCHAR2(20)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_landing
  ACCESS PARAMETERS (
    RECORDS DELIMITED BY NEWLINE SKIP 1
    BADFILE imm_log:'residence.bad' LOGFILE imm_log:'residence.log'
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
    MISSING FIELD VALUES ARE NULL
  )
  LOCATION ('registry_residence.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_doses (
  dose_record_id  VARCHAR2(20),
  child_id        VARCHAR2(20),
  product_code    VARCHAR2(30),
  admin_date      VARCHAR2(20),
  source_system   VARCHAR2(20),
  recorded_date   VARCHAR2(20)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_landing
  ACCESS PARAMETERS (
    RECORDS DELIMITED BY NEWLINE SKIP 1
    BADFILE imm_log:'doses.bad' LOGFILE imm_log:'doses.log'
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
    MISSING FIELD VALUES ARE NULL
  )
  LOCATION ('registry_doses.csv')
) REJECT LIMIT 0;

-- reference extracts written by R (one source of truth for every engine)
CREATE TABLE ext_ref_local_area (
  area_code VARCHAR2(10), area_name VARCHAR2(60), zone_code VARCHAR2(3), rural VARCHAR2(2),
  deprivation_q VARCHAR2(2), hesitancy_pocket VARCHAR2(2), program_area VARCHAR2(2)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_reference
  ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE SKIP 1 NOBADFILE NOLOGFILE
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' MISSING FIELD VALUES ARE NULL)
  LOCATION ('ref_local_area.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_ref_schedule (
  antigen VARCHAR2(10), dose_number VARCHAR2(3), min_age_days VARCHAR2(6),
  min_interval_days VARCHAR2(6), recommended_age_months VARCHAR2(4)
)
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_reference
  ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE SKIP 1 NOBADFILE NOLOGFILE
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' MISSING FIELD VALUES ARE NULL)
  LOCATION ('ref_schedule.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_ref_zone (zone_code VARCHAR2(3), zone_name VARCHAR2(30))
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_reference
  ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE SKIP 1 NOBADFILE NOLOGFILE
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' MISSING FIELD VALUES ARE NULL)
  LOCATION ('ref_zone.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_ref_product (product_code VARCHAR2(10), product_name VARCHAR2(60), live_vaccine VARCHAR2(2))
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_reference
  ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE SKIP 1 NOBADFILE NOLOGFILE
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' MISSING FIELD VALUES ARE NULL)
  LOCATION ('ref_product.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_ref_product_antigen (product_code VARCHAR2(10), antigen VARCHAR2(10))
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_reference
  ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE SKIP 1 NOBADFILE NOLOGFILE
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' MISSING FIELD VALUES ARE NULL)
  LOCATION ('ref_product_antigen.csv')
) REJECT LIMIT 0;

CREATE TABLE ext_ref_utd_requirement (antigen VARCHAR2(10), doses_required VARCHAR2(3))
ORGANIZATION EXTERNAL (
  TYPE oracle_loader DEFAULT DIRECTORY imm_reference
  ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE SKIP 1 NOBADFILE NOLOGFILE
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' MISSING FIELD VALUES ARE NULL)
  LOCATION ('ref_utd_requirement.csv')
) REJECT LIMIT 0;

-- ---------------------------------------------------------------------------
-- reference tables
-- ---------------------------------------------------------------------------
CREATE TABLE ref_zone (
  zone_code  VARCHAR2(3)  CONSTRAINT pk_ref_zone PRIMARY KEY,
  zone_name  VARCHAR2(30) NOT NULL
);

CREATE TABLE ref_local_area (
  area_code         VARCHAR2(10) CONSTRAINT pk_ref_local_area PRIMARY KEY,
  area_name         VARCHAR2(60) NOT NULL,
  zone_code         VARCHAR2(3)  NOT NULL CONSTRAINT fk_area_zone REFERENCES ref_zone,
  rural             NUMBER(1)    NOT NULL CONSTRAINT ck_area_rural CHECK (rural IN (0, 1)),
  deprivation_q     NUMBER(1)    NOT NULL CONSTRAINT ck_area_depr CHECK (deprivation_q BETWEEN 1 AND 5),
  program_area      NUMBER(1)    DEFAULT 0 NOT NULL
);

CREATE TABLE ref_product (
  product_code  VARCHAR2(10) CONSTRAINT pk_ref_product PRIMARY KEY,
  product_name  VARCHAR2(60) NOT NULL,
  live_vaccine  NUMBER(1)    NOT NULL
);

CREATE TABLE ref_antigen (
  antigen         VARCHAR2(10) CONSTRAINT pk_ref_antigen PRIMARY KEY,
  doses_required  NUMBER(2)    NOT NULL          -- doses needed to be UTD at 24 months
);

CREATE TABLE ref_product_antigen (
  product_code  VARCHAR2(10) CONSTRAINT fk_pa_product REFERENCES ref_product,
  antigen       VARCHAR2(10) CONSTRAINT fk_pa_antigen REFERENCES ref_antigen,
  CONSTRAINT pk_ref_product_antigen PRIMARY KEY (product_code, antigen)
);

CREATE TABLE ref_schedule (
  antigen                 VARCHAR2(10) CONSTRAINT fk_sched_antigen REFERENCES ref_antigen,
  dose_number             NUMBER(2),
  min_age_days            NUMBER(5) NOT NULL,
  min_interval_days       NUMBER(5) NOT NULL,
  recommended_age_months  NUMBER(3) NOT NULL,
  CONSTRAINT pk_ref_schedule PRIMARY KEY (antigen, dose_number)
);

-- ---------------------------------------------------------------------------
-- load control and run log
-- ---------------------------------------------------------------------------
CREATE TABLE load_batch (
  batch_id      NUMBER GENERATED ALWAYS AS IDENTITY CONSTRAINT pk_load_batch PRIMARY KEY,
  extract_date  DATE         NOT NULL,
  started_at    TIMESTAMP    DEFAULT SYSTIMESTAMP NOT NULL,
  finished_at   TIMESTAMP,
  status        VARCHAR2(10) DEFAULT 'RUNNING' NOT NULL
                CONSTRAINT ck_batch_status CHECK (status IN ('RUNNING', 'OK', 'FAILED'))
);

CREATE TABLE run_log (
  log_id     NUMBER GENERATED ALWAYS AS IDENTITY CONSTRAINT pk_run_log PRIMARY KEY,
  batch_id   NUMBER,
  logged_at  TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
  step       VARCHAR2(40)  NOT NULL,
  row_count  NUMBER,
  message    VARCHAR2(4000)
);

-- ---------------------------------------------------------------------------
-- registry core
-- ---------------------------------------------------------------------------
CREATE TABLE child (
  child_id              NUMBER(10)  CONSTRAINT pk_child PRIMARY KEY,
  dob                   DATE        NOT NULL,
  sex                   VARCHAR2(1) NOT NULL CONSTRAINT ck_child_sex CHECK (sex IN ('F', 'M', 'X')),
  deceased_date         DATE,
  out_of_province_date  DATE,
  batch_id              NUMBER      NOT NULL,
  CONSTRAINT ck_child_deceased CHECK (deceased_date IS NULL OR deceased_date >= dob)
);

-- residence history, SCD type 2 (valid_to exclusive, NULL = current)
CREATE TABLE child_residence (
  child_id    NUMBER(10)   NOT NULL CONSTRAINT fk_res_child REFERENCES child,
  area_code   VARCHAR2(10) NOT NULL CONSTRAINT fk_res_area REFERENCES ref_local_area,
  valid_from  DATE         NOT NULL,
  valid_to    DATE,
  CONSTRAINT pk_child_residence PRIMARY KEY (child_id, valid_from),
  CONSTRAINT ck_res_interval CHECK (valid_to IS NULL OR valid_to > valid_from)
);

-- every record received, typed, with its data quality outcome
CREATE TABLE dose_stage (
  dose_record_id  NUMBER(12)   CONSTRAINT pk_dose_stage PRIMARY KEY,
  child_id        NUMBER(12),
  product_raw     VARCHAR2(30),
  product_code    VARCHAR2(30),            -- standardized: TRIM + UPPER
  admin_date      DATE,
  admin_date_raw  VARCHAR2(20),
  source_system   VARCHAR2(20),
  recorded_date   DATE,
  reject_reason   VARCHAR2(30),
  batch_id        NUMBER       NOT NULL
);

-- accepted doses: interval-partitioned by year of administration
CREATE TABLE dose_event (
  dose_record_id  NUMBER(12)   NOT NULL,
  child_id        NUMBER(10)   NOT NULL,
  product_code    VARCHAR2(10) NOT NULL CONSTRAINT fk_dose_product REFERENCES ref_product,
  admin_date      DATE         NOT NULL,
  source_system   VARCHAR2(20) NOT NULL,
  recorded_date   DATE,
  batch_id        NUMBER       NOT NULL,
  CONSTRAINT pk_dose_event PRIMARY KEY (dose_record_id) USING INDEX,
  CONSTRAINT fk_dose_child FOREIGN KEY (child_id) REFERENCES child
)
PARTITION BY RANGE (admin_date) INTERVAL (NUMTOYMINTERVAL(1, 'YEAR'))
  (PARTITION p_before_2019 VALUES LESS THAN (DATE '2019-01-01'));

CREATE INDEX ix_dose_event_child ON dose_event (child_id, admin_date) LOCAL;

-- ---------------------------------------------------------------------------
-- data quality
-- ---------------------------------------------------------------------------
CREATE TABLE dq_rule (
  rule_code    VARCHAR2(30)  CONSTRAINT pk_dq_rule PRIMARY KEY,
  priority     NUMBER(3)     NOT NULL,
  dimension    VARCHAR2(20)  NOT NULL CONSTRAINT ck_dq_dim CHECK (dimension IN
               ('COMPLETENESS', 'VALIDITY', 'CONSISTENCY', 'UNIQUENESS', 'TIMELINESS', 'INTEGRITY')),
  entity       VARCHAR2(20)  NOT NULL,
  action       VARCHAR2(10)  NOT NULL CONSTRAINT ck_dq_action CHECK (action IN ('REJECT', 'REPORT')),
  warn_pct     NUMBER(6, 3)  NOT NULL,
  fail_pct     NUMBER(6, 3)  NOT NULL,
  description  VARCHAR2(200) NOT NULL,
  check_sql    VARCHAR2(4000) NOT NULL   -- returns (records_checked, records_failed); binds :b
);

CREATE TABLE dq_result (
  batch_id         NUMBER       NOT NULL,
  rule_code        VARCHAR2(30) NOT NULL CONSTRAINT fk_dqr_rule REFERENCES dq_rule,
  records_checked  NUMBER       NOT NULL,
  records_failed   NUMBER       NOT NULL,
  pct_failed       NUMBER(9, 4) NOT NULL,
  status           VARCHAR2(4)  NOT NULL CONSTRAINT ck_dqr_status CHECK (status IN ('PASS', 'WARN', 'FAIL')),
  CONSTRAINT pk_dq_result PRIMARY KEY (batch_id, rule_code)
);

-- ---------------------------------------------------------------------------
-- coverage
-- ---------------------------------------------------------------------------
CREATE TABLE dose_validity (
  dose_record_id  NUMBER(12)   NOT NULL,
  antigen         VARCHAR2(10) NOT NULL,
  child_id        NUMBER(10)   NOT NULL,
  admin_date      DATE         NOT NULL,
  age_days        NUMBER(6)    NOT NULL,
  pos             NUMBER(3)    NOT NULL,   -- order within the child's antigen series
  valid_flag      NUMBER(1)    NOT NULL,
  dose_number     NUMBER(2),               -- NULL when invalid or beyond the series
  CONSTRAINT pk_dose_validity PRIMARY KEY (dose_record_id, antigen)
);

CREATE TABLE child_coverage (
  child_id          NUMBER(10)   CONSTRAINT pk_child_coverage PRIMARY KEY,
  dob               DATE         NOT NULL,
  birth_month       DATE         NOT NULL,
  birth_year        NUMBER(4)    NOT NULL,
  assessment_date   DATE         NOT NULL,   -- ADD_MONTHS(dob, 24)
  area_code         VARCHAR2(10),
  zone_code         VARCHAR2(3),
  exclusion_reason  VARCHAR2(20),
  n_dtap NUMBER(2) NOT NULL, n_pcv NUMBER(2) NOT NULL, n_mmr NUMBER(2) NOT NULL,
  n_var  NUMBER(2) NOT NULL, n_menc NUMBER(2) NOT NULL,
  utd_dtap NUMBER(1) NOT NULL, utd_pcv NUMBER(1) NOT NULL, utd_mmr NUMBER(1) NOT NULL,
  utd_var  NUMBER(1) NOT NULL, utd_menc NUMBER(1) NOT NULL,
  utd_24m  NUMBER(1) NOT NULL
);
CREATE INDEX ix_cov_zone_year ON child_coverage (zone_code, birth_year);

-- which zones each analyst account may see (used by the VPD policy)
CREATE TABLE user_zone_access (
  username   VARCHAR2(128) NOT NULL,
  zone_code  VARCHAR2(3)   NOT NULL CONSTRAINT fk_uza_zone REFERENCES ref_zone,
  CONSTRAINT pk_user_zone_access PRIMARY KEY (username, zone_code)
);

EXIT
