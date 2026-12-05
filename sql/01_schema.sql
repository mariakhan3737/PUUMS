-- =====================================================================
-- PUUMS - Pakistan Unified Utility Management System
-- 01_schema.sql : Strictly 3NF, cycle-free relational schema (21 tables)
-- Target: Microsoft SQL Server 2017+ / SSMS (T-SQL)
-- =====================================================================
USE master;
GO

IF DB_ID('puums') IS NOT NULL
BEGIN
    ALTER DATABASE puums SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE puums;
END
GO

CREATE DATABASE puums;
GO

USE puums;
GO

-- ---------------------------------------------------------------------
-- Geography & utility providers (City -> Region eliminates city -> province)
-- ---------------------------------------------------------------------
CREATE TABLE City (
    cityId    INT IDENTITY(1,1) PRIMARY KEY,
    cityName  VARCHAR(40) NOT NULL,
    province  VARCHAR(40) NOT NULL,
    CONSTRAINT uq_city_province UNIQUE (cityName, province)
);

CREATE TABLE Region (
    regionId    INT IDENTITY(1,1) PRIMARY KEY,
    regionName  VARCHAR(60) NOT NULL,
    cityId      INT         NOT NULL,
    CONSTRAINT fk_region_city FOREIGN KEY (cityId) REFERENCES City(cityId),
    CONSTRAINT uq_region_city UNIQUE (regionName, cityId)
);

CREATE TABLE Provider (
    providerId    INT IDENTITY(1,1) PRIMARY KEY,
    providerName  VARCHAR(60) NOT NULL UNIQUE,
    utilityType   VARCHAR(30) NOT NULL,
    contactPhone  VARCHAR(15) NULL,
    department    VARCHAR(60) NULL,
    CONSTRAINT chk_utility CHECK (utilityType IN ('Electricity','Gas','Piped Water'))
);

-- ---------------------------------------------------------------------
-- Unified identity (supertype Users + thin subtype EmployeeProfile)
-- ---------------------------------------------------------------------
CREATE TABLE Users (
    userId        INT IDENTITY(1,1) PRIMARY KEY,
    cnic          CHAR(15)     NULL,                 -- required for Citizens
    firstName     VARCHAR(50)  NOT NULL,
    lastName      VARCHAR(50)  NOT NULL,
    phone         VARCHAR(15)  NULL,
    email         VARCHAR(100) NULL,
    passwordHash  VARCHAR(255) NULL,                 -- PBKDF2-SHA256; NULL for no-login drivers
    role          VARCHAR(30)  NOT NULL,
    createdAt     DATETIME2    NOT NULL DEFAULT GETDATE(),
    lastLogin     DATETIME2    NULL,
    CONSTRAINT chk_user_role    CHECK (role IN ('Citizen','Employee','Admin','Super-Admin')),
    CONSTRAINT chk_user_cnic    CHECK (cnic IS NULL OR cnic LIKE '[0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9]'),
    CONSTRAINT chk_citizen_cnic CHECK (role <> 'Citizen' OR cnic IS NOT NULL)
);
CREATE UNIQUE INDEX uq_users_cnic  ON Users(cnic)  WHERE cnic IS NOT NULL;
CREATE UNIQUE INDEX uq_users_email ON Users(email) WHERE email IS NOT NULL;

CREATE TABLE EmployeeProfile (
    userId      INT         PRIMARY KEY,
    jobTitle    VARCHAR(30) NOT NULL,                -- Meter Reader / Dispatcher / Driver / Admin
    providerId  INT         NULL,
    regionId    INT         NULL,
    CONSTRAINT fk_emp_user     FOREIGN KEY (userId)     REFERENCES Users(userId) ON DELETE CASCADE,
    CONSTRAINT fk_emp_provider FOREIGN KEY (providerId) REFERENCES Provider(providerId),
    CONSTRAINT fk_emp_region   FOREIGN KEY (regionId)   REFERENCES Region(regionId)
);

-- ---------------------------------------------------------------------
-- Premises and service connections (Module 1)
-- ---------------------------------------------------------------------
CREATE TABLE Premise (
    premiseId    INT IDENTITY(1,1) PRIMARY KEY,
    houseNo      VARCHAR(20) NOT NULL,
    street       VARCHAR(60) NOT NULL,
    area         VARCHAR(60) NOT NULL,               -- neighborhood/block within region
    premiseType  VARCHAR(30) NOT NULL DEFAULT 'Residential',
    ownerUserId  INT         NOT NULL,
    regionId     INT         NOT NULL,
    CONSTRAINT fk_premise_owner  FOREIGN KEY (ownerUserId) REFERENCES Users(userId),
    CONSTRAINT fk_premise_region FOREIGN KEY (regionId)    REFERENCES Region(regionId),
    CONSTRAINT chk_premise_type  CHECK (premiseType IN ('Residential','Commercial'))
);

CREATE TABLE ServiceConnection (
    connectionId    INT IDENTITY(1,1) PRIMARY KEY,
    consumerNo      VARCHAR(20) NOT NULL UNIQUE,
    meterNo         VARCHAR(20) NOT NULL UNIQUE,
    connectionDate  DATE        NOT NULL,
    status          VARCHAR(30) NOT NULL DEFAULT 'Active',
    premiseId       INT         NOT NULL,
    providerId      INT         NOT NULL,
    CONSTRAINT fk_conn_premise  FOREIGN KEY (premiseId)  REFERENCES Premise(premiseId),
    CONSTRAINT fk_conn_provider FOREIGN KEY (providerId) REFERENCES Provider(providerId),
    CONSTRAINT uq_premise_provider UNIQUE (premiseId, providerId),
    CONSTRAINT chk_conn_status CHECK (status IN ('Active','Inactive'))
);

-- ---------------------------------------------------------------------
-- Tariffs (Module 3 / Setup Screen 1)
-- ---------------------------------------------------------------------
CREATE TABLE Tariff (
    tariffId          INT IDENTITY(1,1) PRIMARY KEY,
    consumerCategory  VARCHAR(30)   NOT NULL,
    fixedCharges      DECIMAL(10,2) NOT NULL DEFAULT 0,
    fpaRate           DECIMAL(8,2)  NOT NULL DEFAULT 0,
    gstPercent        DECIMAL(5,2)  NOT NULL DEFAULT 0,
    effectiveDate     DATE          NOT NULL,
    providerId        INT           NOT NULL,
    CONSTRAINT fk_tariff_provider FOREIGN KEY (providerId) REFERENCES Provider(providerId),
    CONSTRAINT uq_tariff_version  UNIQUE (providerId, consumerCategory, effectiveDate),
    CONSTRAINT chk_tariff_cat     CHECK (consumerCategory IN ('Residential','Commercial')),
    CONSTRAINT chk_tariff_vals    CHECK (fixedCharges >= 0 AND fpaRate >= 0 AND gstPercent BETWEEN 0 AND 100)
);

CREATE TABLE TariffSlab (
    tariffId     INT          NOT NULL,
    slabNumber   INT          NOT NULL,
    minUnits     INT          NOT NULL,
    maxUnits     INT          NULL,                  -- NULL = no upper limit
    ratePerUnit  DECIMAL(8,2) NOT NULL,
    PRIMARY KEY (tariffId, slabNumber),
    CONSTRAINT fk_slab_tariff FOREIGN KEY (tariffId) REFERENCES Tariff(tariffId) ON DELETE CASCADE,
    CONSTRAINT chk_slab CHECK (minUnits >= 0 AND (maxUnits IS NULL OR maxUnits >= minUnits) AND ratePerUnit >= 0)
);

-- ---------------------------------------------------------------------
-- Consumption (Module 2): previousReading derived in vw_MeterReadingUsage
-- ---------------------------------------------------------------------
CREATE TABLE MeterReading (
    readingId         INT IDENTITY(1,1) PRIMARY KEY,
    readingMonth      DATE          NOT NULL,        -- always 1st of month
    readingDate       DATE          NOT NULL,
    currentReading    DECIMAL(12,2) NOT NULL,
    connectionId      INT           NOT NULL,
    recordedByUserId  INT           NOT NULL,
    CONSTRAINT fk_reading_conn FOREIGN KEY (connectionId)     REFERENCES ServiceConnection(connectionId),
    CONSTRAINT fk_reading_emp  FOREIGN KEY (recordedByUserId) REFERENCES EmployeeProfile(userId),
    CONSTRAINT uq_one_reading_per_month UNIQUE (connectionId, readingMonth),
    CONSTRAINT chk_reading_nonneg CHECK (currentReading >= 0)
);

-- ---------------------------------------------------------------------
-- Billing (Module 3): totals & payment status derived in vw_BillBalance
-- ---------------------------------------------------------------------
CREATE TABLE Bill (
    billId        INT IDENTITY(1,1) PRIMARY KEY,
    billingMonth  DATE NOT NULL,
    issueDate     DATE NOT NULL,
    dueDate       DATE NOT NULL,
    occVersion    INT  NOT NULL DEFAULT 0,           -- optimistic concurrency control
    connectionId  INT  NOT NULL,
    CONSTRAINT fk_bill_conn FOREIGN KEY (connectionId) REFERENCES ServiceConnection(connectionId),
    CONSTRAINT uq_bill_per_month UNIQUE (connectionId, billingMonth)
);

CREATE TABLE BillLineItem (
    billId             INT           NOT NULL,
    itemNo             INT           NOT NULL,
    chargeType         VARCHAR(20)   NOT NULL,
    chargeDescription  VARCHAR(100)  NOT NULL,
    units              DECIMAL(12,2) NOT NULL DEFAULT 1,
    unitRate           DECIMAL(10,2) NOT NULL,
    PRIMARY KEY (billId, itemNo),
    CONSTRAINT fk_item_bill FOREIGN KEY (billId) REFERENCES Bill(billId) ON DELETE CASCADE,
    CONSTRAINT chk_charge_type CHECK (chargeType IN ('Slab','Fixed','FPA','GST','Tanker Arrear'))
);

-- ---------------------------------------------------------------------
-- Payments (Module 5): settled payments + separate failed-attempt log
-- ---------------------------------------------------------------------
CREATE TABLE Payment (
    paymentId      INT IDENTITY(1,1) PRIMARY KEY,
    paymentDate    DATETIME2   NOT NULL DEFAULT GETDATE(),
    paymentMethod  VARCHAR(30) NOT NULL,
    CONSTRAINT chk_method CHECK (paymentMethod IN ('Card','Bank Transfer','JazzCash','EasyPaisa','Cash'))
);

CREATE TABLE PaymentAllocation (
    allocationId     INT IDENTITY(1,1) PRIMARY KEY,
    paymentId        INT           NOT NULL,
    billId           INT           NOT NULL,
    allocatedAmount  DECIMAL(12,2) NOT NULL,
    allocationDate   DATETIME2     NOT NULL DEFAULT GETDATE(),
    CONSTRAINT fk_alloc_payment FOREIGN KEY (paymentId) REFERENCES Payment(paymentId),
    CONSTRAINT fk_alloc_bill    FOREIGN KEY (billId)    REFERENCES Bill(billId),
    CONSTRAINT uq_alloc UNIQUE (paymentId, billId),
    CONSTRAINT chk_alloc CHECK (allocatedAmount > 0)
);

CREATE TABLE PaymentAttemptLog (
    attemptId        INT IDENTITY(1,1) PRIMARY KEY,
    userId           INT           NOT NULL,
    attemptedAmount  DECIMAL(12,2) NOT NULL,
    paymentMethod    VARCHAR(30)   NOT NULL,
    errorReason      VARCHAR(255)  NOT NULL,
    attemptedAt      DATETIME2     NOT NULL DEFAULT GETDATE(),
    CONSTRAINT fk_attempt_user FOREIGN KEY (userId) REFERENCES Users(userId),
    CONSTRAINT chk_attempt_method CHECK (paymentMethod IN ('Card','Bank Transfer','JazzCash','EasyPaisa','Cash'))
);

-- ---------------------------------------------------------------------
-- Tankers (Module 4): versioned TankerRate, cycle-free Tanker & Request
-- ---------------------------------------------------------------------
CREATE TABLE TankerRate (
    tankerRateId      INT IDENTITY(1,1) PRIMARY KEY,
    providerId        INT           NOT NULL,
    capacityLiters    INT           NOT NULL,
    baseFlatRate      DECIMAL(10,2) NOT NULL,
    urgencySurcharge  DECIMAL(10,2) NOT NULL DEFAULT 0,
    effectiveDate     DATE          NOT NULL,
    CONSTRAINT fk_trate_provider FOREIGN KEY (providerId) REFERENCES Provider(providerId),
    CONSTRAINT uq_tanker_rate UNIQUE (providerId, capacityLiters, effectiveDate),
    CONSTRAINT chk_trate_vals CHECK (capacityLiters > 0 AND baseFlatRate >= 0 AND urgencySurcharge >= 0)
);

CREATE TABLE Tanker (
    vehicleNo            VARCHAR(15) PRIMARY KEY,
    capacityLiters       INT         NOT NULL,
    status               VARCHAR(30) NOT NULL DEFAULT 'Available',
    lastMaintenanceDate  DATE        NULL,
    driverUserId         INT         NULL,
    CONSTRAINT fk_tanker_driver FOREIGN KEY (driverUserId) REFERENCES EmployeeProfile(userId),
    CONSTRAINT chk_tanker_cap    CHECK (capacityLiters > 0),
    CONSTRAINT chk_tanker_status CHECK (status IN ('Available','Busy','Maintenance'))
);

CREATE TABLE TankerRequest (
    requestId     INT IDENTITY(1,1) PRIMARY KEY,
    deliveryDate  DATE        NOT NULL,
    urgency       VARCHAR(30) NOT NULL DEFAULT 'Standard',
    status        VARCHAR(30) NOT NULL DEFAULT 'Pending',
    isBilled      BIT         NOT NULL DEFAULT 0,
    premiseId     INT         NOT NULL,
    tankerRateId  INT         NOT NULL,
    vehicleNo     VARCHAR(15) NULL,
    CONSTRAINT fk_req_premise FOREIGN KEY (premiseId)    REFERENCES Premise(premiseId),
    CONSTRAINT fk_req_rate    FOREIGN KEY (tankerRateId) REFERENCES TankerRate(tankerRateId),
    CONSTRAINT fk_req_tanker  FOREIGN KEY (vehicleNo)    REFERENCES Tanker(vehicleNo),
    CONSTRAINT chk_req_status CHECK (status IN ('Pending','Dispatched','Delivered','Cancelled')),
    CONSTRAINT chk_urgency    CHECK (urgency IN ('Standard','Urgent'))
);

-- ---------------------------------------------------------------------
-- Complaints (Module 4): linked to ServiceConnection -> zero triangle
-- ---------------------------------------------------------------------
CREATE TABLE Complaint (
    ticketId            INT IDENTITY(1,1) PRIMARY KEY,
    category            VARCHAR(30)   NOT NULL,
    filingDate          DATETIME2     NOT NULL DEFAULT GETDATE(),
    description         NVARCHAR(MAX) NULL,
    status              VARCHAR(30)   NOT NULL DEFAULT 'Open',
    resolutionNotes     NVARCHAR(MAX) NULL,
    connectionId        INT           NOT NULL,
    assignedEmployeeId  INT           NULL,
    CONSTRAINT fk_cmp_conn     FOREIGN KEY (connectionId)       REFERENCES ServiceConnection(connectionId),
    CONSTRAINT fk_cmp_employee FOREIGN KEY (assignedEmployeeId) REFERENCES EmployeeProfile(userId),
    CONSTRAINT chk_cmp_cat     CHECK (category IN ('Outage','Billing Error','Meter Fault','Leakage')),
    CONSTRAINT chk_cmp_status  CHECK (status IN ('Open','In Progress','Resolved'))
);

CREATE TABLE ComplaintStatusLog (
    logId      INT IDENTITY(1,1) PRIMARY KEY,
    ticketId   INT         NOT NULL,
    oldStatus  VARCHAR(30) NULL,
    newStatus  VARCHAR(30) NOT NULL,
    changedAt  DATETIME2   NOT NULL DEFAULT GETDATE(),
    CONSTRAINT fk_log_ticket FOREIGN KEY (ticketId) REFERENCES Complaint(ticketId)
);

-- ---------------------------------------------------------------------
-- Billing run audit log (Screen 18)
-- ---------------------------------------------------------------------
CREATE TABLE BillingRun (
    runId           INT IDENTITY(1,1) PRIMARY KEY,
    billingMonth    DATE      NOT NULL,
    providerId      INT       NULL,                  -- NULL = all providers
    billsGenerated  INT       NOT NULL DEFAULT 0,
    billsSkipped    INT       NOT NULL DEFAULT 0,
    billsFailed     INT       NOT NULL DEFAULT 0,
    runByUserId     INT       NOT NULL,
    runAt           DATETIME2 NOT NULL DEFAULT GETDATE(),
    CONSTRAINT fk_run_provider FOREIGN KEY (providerId)  REFERENCES Provider(providerId),
    CONSTRAINT fk_run_user     FOREIGN KEY (runByUserId) REFERENCES Users(userId)
);

-- Helpful indexes
CREATE INDEX idx_premise_owner  ON Premise(ownerUserId);
CREATE INDEX idx_bill_due       ON Bill(dueDate);
CREATE INDEX idx_attempt_user   ON PaymentAttemptLog(userId, attemptedAt);
CREATE INDEX idx_tariff_lookup  ON Tariff(providerId, consumerCategory, effectiveDate);
GO
