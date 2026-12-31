#!/bin/bash
# QUI ELM-Wet long spinup (Sol login node). Replaces qui_wet_ad_setup.sh for the big run.
# Changes against qui_wet_ad_setup.sh (577d494):
#  - nitrogen supplied for the first years (nyears_ad_carbon_only = 20). The build-namelist never writes this variable, so
#    the code default 0 applied; and the test is on the model year, so a run dated 2018 would miss it anyway. Years start at 0002.
#    Even years use 2018 forcing and 2018 water level, odd years 2019.
#  - 1850 CO2 and N deposition, as the ELM-SPRUCE spinup (COMPSET_YR=2000 restores the old setting)
#  - 12 h walltime; refuses to overwrite an existing case; 'final' stage added (normal decomposition from the AD restart)
#  - 6 GB requested (the Sol default is 2 GB; qui_wet_ad was killed at that limit)
#  - optional MSIG=<m> sets wetl_micro_sigma, the soil-surface spread for the CH4 inundated fraction (needs that commit)
# Needs the Sol checkout on branch sol-port at 577d494 or later (git pull; not local-port, which holds the Mac/Docker setup).
# Existing qui_wet_ad and qui_wet_diag_pft4 used taxmode extend: do not use their restarts. This script does not touch them.
# Usage:  bash qui_wet_spinup_setup.sh check        10 years normal, cycled forcing -> case qui_wet_check10
#         bash qui_wet_spinup_setup.sh ad           200 years accelerated   -> case qui_wet_ad3
#         bash qui_wet_spinup_setup.sh final        50 years normal, from the last qui_wet_ad3 restart -> case qui_wet_final
#   then  sbatch $E3SM_SRC/sol/smoke_build_run.sh <case>
STAGE=${1:?check, ad or final}
source /scratch/$USER/elm_work/ELM_Wet/sol/e3sm_env.sh
W=/scratch/$USER/elm_work
git -C $E3SM_SRC merge-base --is-ancestor 577d494 HEAD 2>/dev/null || { echo "ERROR: $E3SM_SRC is at $(git -C $E3SM_SRC log --oneline -1); run: git -C $E3SM_SRC pull --ff-only (branch sol-port)"; exit 1; }
if [ -n "${MSIG:-}" ] && ! grep -q wetl_micro_sigma $E3SM_SRC/components/elm/src/main/controlMod.F90; then
  echo "ERROR: MSIG is set but this source has no wetl_micro_sigma"; exit 1; fi
DIN=$W/e3sm_inputdata
SITE=1x1pt_PE-QFR
CY=${COMPSET_YR:-1850}
TAG=${MSIG:+_ms${MSIG#*.}}          # MSIG=0.05 -> case names end in _ms05, so both variants can coexist
ADCASE=${ADCASE:-qui_wet_ad3$TAG}
case $STAGE in
  check) CNAME=qui_wet_check10$TAG; NY=${NY:-10}; REST=5; SPIN=0; START=0002-01-01; FIN= ;;
  ad)    CNAME=$ADCASE;       NY=${NY:-200}; REST=25; SPIN=1; START=0002-01-01; FIN= ;;
  final) CNAME=qui_wet_final$TAG; NY=${NY:-50};  REST=10; SPIN=0
         RD=$(cd $W/e3sm_cases/$ADCASE 2>/dev/null && ./xmlquery --value RUNDIR)
         [ -n "$RD" ] || { echo "ERROR: case $ADCASE not found"; exit 1; }
         FIN=${FINIDAT:-$(ls $RD/$ADCASE.elm.r.*-01-01-00000.nc 2>/dev/null | tail -1)}
         [ -s "$FIN" ] || { echo "ERROR: no restart in $RD"; exit 1; }
         Y=$(basename $FIN | sed 's/.*\.r\.\([0-9]*\)-01-01.*/\1/')
         [ $((10#$Y % 2)) -eq 0 ] || { echo "ERROR: restart year $Y is odd; forcing and water level would shift"; exit 1; }
         START=$Y-01-01 ;;
  *) echo "ERROR: stage must be check, ad or final"; exit 1 ;;
esac
CASE=$W/e3sm_cases/$CNAME
[ -e $CASE ] && { echo "ERROR: $CASE exists"; exit 1; }
SURF=$DIN/lnd/clm2/surfdata_map/surfdata_${SITE}_wet_simyr2000.nc
PWET=$DIN/lnd/clm2/paramdata/clm_params_elmwet_qui.nc
for f in $SURF $PWET $DIN/atm/datm7/$SITE/CLM1PT_data/2018-01.nc $DIN/atm/datm7/$SITE/CLM1PT_data/2019-12.nc; do
  [ -s $f ] || { echo "ERROR: missing $f (made by sol/make_qui_e3sm_inputs.py and sol/make_wet_params.py)"; exit 1; }
done

$E3SM_SRC/cime/scripts/create_newcase --case $CASE --res ELM_USRDAT \
   --compset ${CY}_DATM%1PT_ELM%BGC_SICE_SOCN_SROF_SGLC_SWAV \
   --machine sol --compiler intel --mpilib impi --queue public --walltime 12:00:00 || exit 1
cd $CASE || exit 1
./xmlchange NTASKS=1,NTHRDS=1,ROOTPE=0
ACCT=$(sacctmgr -nP show assoc user=$USER format=account | head -1)
[ -n "$ACCT" ] && ./xmlchange PROJECT=$ACCT
./xmlchange ELM_USRDAT_NAME=$SITE
./xmlchange ATM_DOMAIN_PATH=$DIN/share/domains/domain.clm,LND_DOMAIN_PATH=$DIN/share/domains/domain.clm
./xmlchange ATM_DOMAIN_FILE=domain.lnd.$SITE.nc,LND_DOMAIN_FILE=domain.lnd.$SITE.nc
./xmlchange DATM_CLMNCEP_YR_START=2018,DATM_CLMNCEP_YR_END=2019,DATM_CLMNCEP_YR_ALIGN=2
./xmlchange RUN_STARTDATE=$START,STOP_OPTION=nyears,STOP_N=$NY,REST_OPTION=nyears,REST_N=$REST,DOUT_S=FALSE,PIO_TYPENAME=netcdf
[ $SPIN = 1 ] && ./xmlchange --append ELM_BLDNML_OPTS=" -bgc_spinup on"
sed -i 's/--exclusive/--mem=6G/' env_batch.xml
if [ $SPIN = 1 ]; then FREQ="-8760, -8760"; else FREQ="0, 0"; fi
[ $SPIN = 1 ] && CONLY=" nyears_ad_carbon_only = 20" || CONLY=
cat > user_nl_elm <<EON
$CONLY
 fsurdat = '$SURF'
 paramfile = '$PWET'
 finidat = '$FIN'
 read_wetl_surf_wat_elev_from_surf = .true.
 wetl_pft = 4
 wetl_col1_wt = 0.64
 wetl_col1_elev_offset = 150.
 wetl_elev_yr_first = 2018
 wetl_elev_yr_last = 2019
 hist_nhtfrq = $FREQ
 hist_mfilt = 1, 1
 hist_dov2xy = .true., .false.
 hist_type1d_pertape = ' ', 'COLS'
 hist_fincl2 = 'ZWT', 'H2OSFC', 'FINUNDATED', 'FCH4', 'CH4PROD', 'TOTSOMC', 'TOTVEGC', 'TOTLITC', 'SMINN', 'QDRAI', 'QOVER'
EON
[ -n "${MSIG:-}" ] && echo " wetl_micro_sigma = $MSIG" >> user_nl_elm
echo " taxmode = 'cycle', 'cycle', 'cycle'" > user_nl_datm
./case.setup || exit 1
./preview_namelists || exit 1
./check_input_data --download          # the 1850 aerosol file is fetched here the first time
bad=0
ck() { grep -qE "$2" CaseDocs/$1 && echo "ok   $3" || { echo "FAIL $3"; bad=1; }; }
ck datm_in "taxmode *= *'cycle' *, *'cycle' *, *'cycle'" "taxmode cycle on the three streams"
ck lnd_in "spinup_state *= *$SPIN" "spinup_state $SPIN"
ck lnd_in "finidat *= *'${FIN:- *}'" "finidat '${FIN}'"
ck lnd_in "wetl_elev_yr_last *= *2019" "water level years cycle"
ck lnd_in "wetl_col1_elev_offset *= *150" "hummock 150 mm above hollow"
ck lnd_in "fin_use_fsat *= *.true." "CH4 inundated fraction follows the prescribed level"
[ $SPIN = 1 ] && ck lnd_in "nyears_ad_carbon_only *= *20" "nitrogen supplied through year 20"
[ -n "${MSIG:-}" ] && ck lnd_in "wetl_micro_sigma *= *$MSIG" "wetl_micro_sigma $MSIG m"
grep -q -- '--mem=6G' .case.run && echo 'ok   6 GB requested' || { echo 'FAIL 6 GB not in .case.run'; bad=1; }
grep -E "co2_ppmv|stream_year_first_ndep" CaseDocs/lnd_in
./check_input_data || bad=1
[ $bad = 0 ] && echo "== ready; next: sbatch $E3SM_SRC/sol/smoke_build_run.sh $CNAME" || { echo "== NOT ready"; exit 1; }
