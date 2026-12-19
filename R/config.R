# Study parameters, geography and the immunization schedule.
# Everything that the generator, the R analytics, the Oracle build and the SPSS
# syntax must agree on is defined here once, and written to data/reference/ so
# Oracle and SPSS read the same values.

#' Assessment date: coverage is assessed for children who turned 24 months by this date.
AS_OF_DATE <- as.Date("2026-11-30")

#' Birth cohorts in the registry.
BIRTH_START <- as.Date("2019-01-01")
BIRTH_END <- as.Date("2024-11-30")

#' Survey frame: children aged 24-35 months on the as-of date.
SURVEY_FRAME_START <- as.Date("2023-12-01")
SURVEY_FIELD_DATE <- as.Date("2026-10-15")

#' Annual births (scaled down from Alberta's ~50,000 so the build runs in CI).
BIRTHS_PER_YEAR <- 8000L

#' Grace period applied to minimum ages and intervals (days).
GRACE_DAYS <- 4L

#' Release rules for survey estimates (coefficient of variation, %).
CV_RELEASE <- c(A = 16.6, E = 33.3)

zones <- function() {
  data.frame(
    zone_code = c("SOU", "CAL", "CEN", "EDM", "NOR"),
    zone_name = c("South", "Calgary", "Central", "Edmonton", "North"),
    birth_share = c(0.09, 0.35, 0.12, 0.31, 0.13),
    stringsAsFactors = FALSE
  )
}

#' Thirty fictional local areas, six per zone.
#'
#' Rurality and deprivation are fixed (not random) so that the geography is
#' identical in every run. Two South areas are the planted hesitancy pocket and
#' three Edmonton areas run the reminder-recall program.
local_areas <- function() {
  z <- zones()
  la <- expand.grid(i = 1:6, zone_code = z$zone_code, stringsAsFactors = FALSE)
  la$area_code <- sprintf("%s-%02d", la$zone_code, la$i)
  # deprivation quintile (1 = least deprived) and rurality pattern per zone
  depr <- list(SOU = c(3, 4, 5, 5, 2, 4), CAL = c(1, 2, 3, 4, 5, 2),
               CEN = c(3, 4, 4, 5, 3, 2), EDM = c(4, 3, 5, 1, 2, 3),
               NOR = c(4, 5, 5, 3, 4, 5))
  rural <- list(SOU = c(0, 1, 1, 1, 0, 1), CAL = c(0, 0, 0, 0, 0, 1),
                CEN = c(0, 1, 1, 1, 0, 1), EDM = c(0, 0, 0, 0, 0, 1),
                NOR = c(0, 1, 1, 1, 1, 1))
  la$deprivation_q <- unlist(Map(function(zc, i) depr[[zc]][i], la$zone_code, la$i))
  la$rural <- unlist(Map(function(zc, i) rural[[zc]][i], la$zone_code, la$i))
  # relative size of the area inside its zone
  w <- c(1.3, 1.1, 0.9, 0.8, 1.0, 0.9)
  la$size_weight <- w[la$i]
  la$area_name <- paste(
    c("Riverbend", "Coulee", "Prairie Rose", "Badger Hill", "Old Mill", "Sage Flats",
      "Bowmont", "Elbow Park", "Nose Creek", "Fish Creek", "Glenmore", "Springbank",
      "Aspen Ridge", "Red Deer River", "Sylvan", "Battle Creek", "Pine Lake", "Clearwater",
      "Riverlot", "Mill Woods", "Strathcona", "Capilano", "Castle Downs", "Parkland",
      "Peace Valley", "Lesser Slave", "Athabasca", "Smoky", "Wapiti", "Hay River")
  )
  la$hesitancy_pocket <- as.integer(la$area_code %in% c("SOU-03", "SOU-04"))
  la$program_area <- as.integer(la$area_code %in% c("EDM-01", "EDM-02", "EDM-03"))
  la$i <- NULL
  la[, c("area_code", "area_name", "zone_code", "rural", "deprivation_q",
         "size_weight", "hesitancy_pocket", "program_area")]
}

#' Reminder-recall program start: applies to children born on/after this date
#' in program areas (their 18-month visit falls from July 2024 onward).
PROGRAM_BIRTH_START <- as.Date("2023-01-01")

#' Pandemic service disruption window (visits falling inside it are less likely
#' to happen on time).
PANDEMIC_START <- as.Date("2020-03-15")
PANDEMIC_END <- as.Date("2021-09-30")

#' Routine schedule, simplified from a typical Canadian childhood schedule.
#'
#' min_age_days applies to the dose, min_interval_days is measured from the
#' previous *valid* dose of the same antigen. Doses beyond the series length are
#' valid but not counted.
schedule <- function() {
  data.frame(
    antigen = c(rep("DTAP", 4), rep("PCV", 3), rep("MMR", 2), rep("VAR", 2), "MENC"),
    dose_number = c(1:4, 1:3, 1:2, 1:2, 1L),
    min_age_days = c(42, 70, 98, 365, 42, 70, 365, 365, 393, 365, 449, 365),
    min_interval_days = c(0, 28, 28, 183, 0, 28, 56, 0, 28, 0, 84, 0),
    recommended_age_months = c(2, 4, 6, 18, 2, 4, 12, 12, 18, 12, 18, 12),
    stringsAsFactors = FALSE
  )
}

#' Doses required to be up to date (UTD) at 24 months.
utd_requirements <- function() {
  data.frame(antigen = c("DTAP", "PCV", "MMR", "VAR", "MENC"),
             doses_required = c(4L, 3L, 2L, 2L, 1L), stringsAsFactors = FALSE)
}

#' Products in the registry and the antigens each one counts toward.
products <- function() {
  data.frame(
    product_code = c("HEXA", "PENTA", "PCV13", "MMR", "VAR", "MMRV", "MENC"),
    product_name = c("DTaP-IPV-Hib-HB", "DTaP-IPV-Hib", "Pneumococcal conjugate 13-valent",
                     "Measles-mumps-rubella", "Varicella", "Measles-mumps-rubella-varicella",
                     "Meningococcal C conjugate"),
    live_vaccine = c(0, 0, 0, 1, 1, 1, 0),
    stringsAsFactors = FALSE
  )
}

product_antigens <- function() {
  data.frame(
    product_code = c("HEXA", "PENTA", "PCV13", "MMR", "VAR", "MMRV", "MMRV", "MENC"),
    antigen = c("DTAP", "DTAP", "PCV", "MMR", "VAR", "MMR", "VAR", "MENC"),
    stringsAsFactors = FALSE
  )
}

#' Survey item wording (written for this project, not taken from a published instrument).
survey_items <- function() {
  data.frame(
    item = c("c1", "c2", "c3", "c4", "c5", "c6", "a1", "a2", "a3"),
    scale = c(rep("confidence", 6), rep("access", 3)),
    reverse = c(1, 1, 0, 0, 1, 0, 0, 0, 0),
    label = c(
      "Childhood vaccines are safe",
      "Vaccines work well to prevent serious diseases",
      "I worry about serious side effects from vaccines",
      "Children get more vaccines than are good for them",
      "I trust what public health tells me about vaccines",
      "I have put off a vaccine for my child for reasons other than illness",
      "It is hard to get an appointment that fits my schedule",
      "Getting to the clinic is difficult (distance, transport)",
      "I am not sure when my child's next vaccine is due"
    ),
    stringsAsFactors = FALSE
  )
}

#' Project root (works from the package, tests and scripts).
project_root <- function() {
  d <- normalizePath(getwd())
  while (!file.exists(file.path(d, "DESCRIPTION"))) {
    parent <- dirname(d)
    if (identical(parent, d)) stop("project root (DESCRIPTION) not found")
    d <- parent
  }
  d
}

path_in <- function(...) file.path(project_root(), ...)
