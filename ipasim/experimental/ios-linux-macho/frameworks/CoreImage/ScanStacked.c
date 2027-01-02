// PDF417 (ISO/IEC 15438): rows of codewords of 17 modules, each four bars and four gaps, between the same two patterns of bars from top to
// bottom. The first bar is as tall as the code, so it is found among the dark shapes (ScanMatrix.c).
#include "Scan.h"
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

// The bars of the codewords 0 to 928 in the rows 3n, 3n + 1 and 3n + 2 (annex A): 15 modules, 1 is dark, as three digits in base 32. Before them
// is a dark module, after them a light one. Made by encoding known messages, not copied from a program.
static const char BARS[3][929 * 3 + 1] = {
    {"QN0TBOULUQJGT9SUKVL30QHOL1GA10L0OA0GLN0QROTDULJGQPSTCVB30LHOB1GBN0LROQTUBJGLPSQSVBHOLOUBROLTUBPSLSVBTUUNTQBGT5SUIVKJ0Q9OT4UKHGQ8S910KGOQ8E"
     "90GKGC908KRGQDST6V9J0KPOQCU9HGKOSQCF9GOKOE9RGKTSQEV9POKSU9OSKSF9TSKUV9SU9SFKB0Q5OT2UK9GQ4ST2F8H0K8OQ4E8GGK8C8G88G48R0KDOQ6U8PGKCSQ6F8OOKCE"
     "8OC8O68TOKEU8SSKEF8SE8UUK5GQ2ST1F890K4OQ2E88GK4CQ27888K46884K438DGK6SQ3F8COK6E8CCK678C68C3K7F8E7850K2OQ1E84GK2CQ17848K26844K2384286O86C866"
     "82GQ0NK16K13821PBGSLSUAVIJ0P9OSKUIHGP8SSKF510IGO50GIRGPDSSMV5J0IPOPCU5HGIOS5GO5GC5RGITSPEV5POISU5OS5OE5TSIUV5SU5UVRB0TLOUQUR9GTKSUQFMH0R8O"
     "TKEMGGR8CTK7MG8R86IB0P5OSIUMR0I9GP4SSIFMPGRCSTMFDH04GGI8CP47DGGMOCDG84R0IDOP6UDR04PGICSP6FDPGMSSREFDOO4OCDOC4TOIEUDTO4SSIEFDSSMUFDSE4UUDUU"
     "4UFDUFR5GTISUPFM90R4OTIEM8GR4CTI7M88R46M84M82I5GP2SSHFMDGI4OP2ECP048GR6EP27COG488I46CO8MC6I434824DGI6SP3FCTG4COI6ECSOMEEI67CSC4C64C34ESI7F"
     "CUS4EECUE4E7CU7CVFM50R2OTHEM4GR2CTH7M48R26M44R23M42M41450I2OP1ECD044GI2CP17CCGM6CR37CC8444I23CC4M63CC246OI3ECEO46CI37CECM77CE6463CE3CFECF7"
     "M2GR1CTGNM28R16M24R13M22M2142GI1CP0NC6G428I16C68M36I13C64422C6242143CC7CC76C73R0MR0JM11I0M414C34C32C31HB0OLOSAUH9GOKS2H0H8OOKE2GGH8C2G82G4"
     "2R0HDOOMU2PGHCSOMF2OOHCE2OC2O62TOHEU2SSHEF2SE2UU2UFPLGSQSUDFJ90PKOSQEJ8GPKCSQ7J88PK6J84PK3H5GOISS9FJDGH4OOIE6P028GPMEOI76OGJCCH466O82846O4"
     "2DGH6SOJF6TG2COPNF6SOJEEH676SC2C66S62ESH7F6US2EE6UE2E72FF6VFRL0TQOUTERKGTQCUT7RK8TQ6RK4TQ3RK2J50PIOSPEND0J4GTRESP7NCGRMCTR7NC8J44PI3NC4RM3"
     "J41250H2OOHE6D024GH2COH7ET06CGJ6CPJ7ESGNECRN7H23ES86C4J63ES424126OH3E6EO26CH37EUO6ECJ77EUCNF72636E327E6FE277EVE6F7RIGTPCUSNRI8TP6RI4TP3RI2"
     "RI1J2GPHCSONN6GJ28TPNN68RJ6PH3N64J22N62J21N6122GH1COGN66G228H16EEG668J36H13EE8N76222EE466222166123CH1N67C236EFC676233EF667323NEFNRH8TOMRH4"
     "TOJRH2RH1J18PGMN38J14PGJN34RHJN32J11N31218H0M638214H0JE78634J1JE74N3J211E72631E7163ME7ME7JTOBRGHPGBJ0IJ0H20K61KE3K20H61HGLG190GKO18GGKCOA7"
     "188GK6184GK31DGGMSOBF1COGME1CCGM71C61C31ESGNF1EE1E71FFHL0OQOSDEHKGOQCHK8OQ6HK4OQ3HK2150GIOO9E3D014GOREO973CGHMCOR73C8144GI33C4HM314116OGJE"
     "3EO16CGJ73ECHN73E616317E3FE1773F7PQGSTCUENPQ8ST6PQ4ST3PQ2PQ1HIGOPCJMGHI8OP6JM8PR6OP3JM4HI2JM2HI1JM112GGHC36G128OPN7EG368HJ6GH37E8JN61227E4"
     "36212136113CGHN37C1367FC3761337F637313N37N7FNTT8UUMTT4UUJTT2TT1PP8SSMRR8TTMSSJRR4TTJRR2PP1RR1HH8OOMJJ8HH4OOJNN8JJ4PPJNN4RRJHH1NN2JJ1NN1118"
     "GGM338114GGJ778334HHJFF8774JJJ111FF4NNJ331FF211M33M11J77M33JFFM77JFFJTSKUUBTSITSHPOKSSBRPKTSRRPIPOHRPHHGKOOBJHKHGINJKJHIHGHNJIJHHNJH10KGGB"
     "31KHGR73K31I10HF7K73I31HF7I73HF7H31RF7RTS9ROQROPJGQNHQNHP30Q71QF3QF3P0L00KGGAC0K80K40K20MO0MC0M60M30NE0N7GQGGQ8OD6GQ4OD3GQ2GQ10IGG9C1MGGRC"
     "G961M8GR61M4GR31M20I11M10JCG9N1NCGRN1N60J31N30JN1NNOT8OT4OT2OT1GP8HR8OTMOCJHR4OTJHR2GP1HR10H81J80H4G8J3N81J40H23N41J20H13N21J10HM1JM0HJ3NM"
     "1JJ3NJSUKSUISUHOSKPTKSURPTIOSHPTHGOKOCBHPKOSRJRKHPIGOHJRIHPHJRH0GKG8B1HKGOR3JK1HI0GH7NK3JI1HH7NI3JH0GR1HR3JR7NRUVAUV9SUATUQSU9TUPOSAPSQOS9"
     "RTQPSPRTPGOAHOQGO9JPQHOPNRQ"},
    {"ULGVAST90UKOVAET8GUKCVA7T88UK6T84UK3T82TDGUMSVBFQP0TCOUMEQOGTCCUM7QO8TC6QO4TC3QO2QTGTESUNFLP0QSOTEELOGQSCTE7LO8QS6LO4QS3LO2LTGQUSTFFBP0LSO"
     "QUEBOGLSCQU7BO8LS6BO4LS3BTGLUSQVFBSOLUEBSCLU7BS6BUSLVFBUEBU7T50UIOV9ET4GUICV97T48UI6T44UI3T42T41QD0T6OUJEQCGT6CUJ7QC8T66QC4T63QC2QC1KT0QEO"
     "T7EKSGQECT77KS8QE6KS4QE3KS2KS19T0KUOQFE9SGKUCQF79S8KU69S4KU39S29UOKVE9UCKV79U69U39VE9V7T2GUHCV8NT28UH6T24UH3T22T21Q6GT3CUHNQ68T36Q64T33Q62"
     "Q61KEGQ7CT3NKE8Q76KE4Q73KE2KE18UGKFCQ7N8U8KF68U4KF38U28U18VCKFN8V68V38VNT18UGMT14UGJT12T11Q38T1MQ34T1JQ32Q31K78Q3MK74Q3JK72K718F8K7M8F4K7J"
     "8F28F18FM8FJT0KUGBT0IT0HQ1KT0RQ1IQ1HK3KQ1RK3IK3H87KK3R87I87HT0AT09Q0QQ0PK1QK1PSL0UAOV5ESKGUACV57SK8UA6SK4UA3SK2SK1PD0SMOUBEPCGSMCUB7PC8SM6"
     "PC4SM3PC2PC1IT0PEOSNEISGPECSN7IS8PE6IS4PE3IS2IS15T0IUOPFE5SGIUCPF75S8IU65S4IU35S25UOIVE5UCIV75U65U35VE5V7UQGVDCDFOUQ8VD6D7SUQ4VD3D3UUQ2UQ1"
     "SIGU9CV4NTMGSI8VDNTM8UR6U93TM4SI2TM2SI1TM1P6GSJCU9NREGP68SJ6RE8TN6SJ3RE4P62RE2P61RE1IEGP7CSJNMUGIE8P76MU8RF6P73MU4IE2MU2IE1MU14UGIFCP7NDUG"
     "4U8IF6DU8MV6IF3DU44U2DU24U14VCIFNDVC4V6DV64V3DV34VNUP8VCMCNSUP4VCJCJUUP2CHVUP1SH8U8MTJ8SH4U8JTJ4UPJTJ2SH1TJ1P38SHMR78P34SHJR74TJJR72P31R71"
     "I78P3MMF8I74P3JMF4R7JMF2I71MF14F8I7MCV84F4I7JCV4MFJCV24F1CV14FMCVM4FJCVJUOKVCBCBUUOIC9VUOHSGKU8BTHKUORTHISGHTHHP1KSGRR3KP1IR3IP1HR3HI3KP1R"
     "M7KR3RM7II3HM7H47KI3RCFK47ICFI47HCFH47RCFRUOAC5VUO9SGATGQSG9TGPP0QR1QP0PR1PI1QM3QI1PM3P43QC7Q43PC7PUO5SG5TGDP0DR0TI0TM1TSAGU5CV2NSA8U56SA4"
     "U53SA2SA1OMGSBCU5NOM8SB6OM4SB3OM2OM1HEGONCSBNHE8ON6HE4ON3HE2HE12UGHFCONN2U8HF62U4HF32U22U12VCHFN2V62V32VNUD8V6M6NSUD4V6J6JUUD26HVUD1S98U4M"
     "SR8S94U4JSR4UDJSR2S91SR1OJ8S9MPN8OJ4S9JPN4SRJPN2OJ1PN1H78OJMJF8H74OJJJF4PNJJF2H71JF12F8H7M6V82F4H7J6V4JFJ6V22F16V12FM6VM2FJ6VJVEKENONBUVEI"
     "EJSN9VVEHEHUEGVUCKV6B6BUUTKVERERU69VUTIUCHEPVUTHS8KU4BSPKS8ITRKUTRS8HTRISPHTRHOHKS8RPJKOHIRNKPJIOHHRNIPJHRNHH3KOHRJ7KH3INFKJ7IH3HNFIJ7HNFH"
     "27KH3R6FK27IEVK6FI27HEVI6FHEVH27R6FRVEAEBSN5VVE9E9UE8VUCA65VUSQUC9EDVUSPS8ASOQS89TPQSOPTPPOGQPHQOGPRJQPHPRJPH1QJ3QH1PN7QJ3PN7P23Q67Q23PEFQ"
     "67PEFPVE5E5UE4VUC5USDS85SODTOTOGDPGTRHTH0TJ1TN3T21T63TE7TE2VS58U2MS54U2JS52S51OB8S5MOB4S5JOB2OB1GN8OBMGN4OBJGN2GN11F8GNM1F4GNJ1F21F11FM1FJ"
     "U6KV3B3BUU6I39VU6HS4KU2BSDKS4ISDIS4HSDHO9KS4RORKO9IORIO9HORHGJKO9RHNKGJIHNIGJHHNH17KGJR3FK17I3FI17H3FH17R3FRV7A7BSJLVV7979U78VU6A35VUEQU69"
     "7DVUEPS4ASCQS49STQSCPSTPO8QOPQO8PPRQOPPPRPGHQHJQGHPJNQHJPJNP13Q37Q13P7FQ37P7FPFBONLUF9SNKVF8UF8FV7575UVFDFDU74VFCVU65UEDUUTS45SCDSSTTTTO8D"
     "OOTPPTRRTGGTHHTJJTNNT11T33T77TF5SNIVF4UF4F72VF6VF2UF2FF1FS2KS2IS2HO5KS2RO5IO5HGBKO5RGBIGBH0NKGBR0NI0NH0NRU3A1LVU39S2AS6QS29S6PO4QODQO4PODP"
     "G9QGRQG9PGRP0JQ1NQ0JP1NPV3L3LU3KVU35U7DS25S6DSETO4DOCTOTTG8TGPTHRT0HT1JT3NT7LSJQV7KU7KF3IV7MVFLONQUFKSNQFFKEFK77IUFMU7IFFMFFISNPFFIEFI77HF"
     "FJFFHEFH7FGNO2QO2PG5QG5P0BQ0BPS3DO2DO6TG4TGDT09T0RT1QV3QU3QF7QSJTF7QE7Q73PF7RFFQONTEFQCNT7FQ6FQ37PEFRE7P7FR7FPCNSNFP6FP37ONFPNFOMFOJ1TF3TE"
     "3T77TCJUN7T67T33SN7TN7SM7SJ"},
    {"LFGQNSAF0L7OQJUA7GL3SQHVA3OL1UA1SVB8BFGLNSVB4B7OLJUVB2B3SLHVVB1B1UUN8VBMBNSUN4VBJBJUUN2BHVUN1TF8UNMTF4UNJTF2TF1QV8TFMQV4TFJQV2QV1LV8QVMLV4"
     "QVJLV29F0KNOQBU97GKJSQ9V93OKHU91SKGV90UV9K9NOKRUV9I9JSKPVV9H9HU9GVUJKV9R9RUUJI9PVUJHT7KUJRT7IT7HQFKT7RQFIQFHKVKQFRKVIKVH8NGKBSQ5V8JOK9U8HS"
     "K8V8GU8GFV8Q8RSKDVV8P8PU8OVUHQ8TVUHPT3QT3PQ7QQ7PKFQKFP8BOK5U89SK4V88U88FV8D8DU8CVUGTT1TQ3T85SK2V84U84F86V82U82F5F0INOPBU57GIJSP9V53OIHU51S"
     "IGV50UV5K5NOIRUV5I5JSIPVV5H5HU5GVUBKV5R5RUUBI5PVUBHSNKUBRSNISNHPFKSNRPFIPFHIVKPFRIVIIVHMNGRBSTLVD70MJOR9UD3GMHSR8VD1OMGUD0SMGFD0E4NGIBSP5V"
     "DNG4JOI9UDJOMPUI8VDHS4GUDGU4GFDGFV4Q4RSIDVVDQV4PDRS4PUVDPDPU4OVDOVU9Q4TVURQU9PDTVURPSJQTNQSJPTNPP7QRFQP7PRFPIFQIFPCN0MBOR5UCJGM9SR4VCHOM8U"
     "CGSM8FCGECG74BOI5UCRO49SI4VCPSMCVCOU48FCOFV4D4DUVCTCTU4CVCSVU8TUPTSHTTJTP3TR7TI7TCBGM5SR2VC9OM4UC8SM4FC8EC8745SI2VCDS44UCCU44FCCF46VCEVC5O"
     "M2UC4SM2FC4EC4742UC6U42FC6FC2SM1FC2EC2741FC3FC1EC172NGHBSOLV2JOH9U2HSH8V2GU2GFV2Q2RSHDVV2P2PU2OVU5Q2TVU5PSBQSBPONQONPHFQHFP6N0JBOPLU6JGJ9S"
     "PKV6HOJ8U6GSJ8F6GE6G72BOH5U6RO29SH4V6PSJCV6OU28F6OFV2D2DUV6T6TU2CV6SVU4TUDTS9TSRTOJTPNTH7TNBGRLSTQVEJ0N9ORKUEHGN8SRKFEGON8EEGCN87EG66BGJ5S"
     "PIVERG69OJ4UEPONCUJ4FEOS68EEOE687EO725SH2V6DS24UETS6CU24FESU6CFESF26V6EVEUVEB0N5ORIUE9GN4SRIFE8ON4EE8CN47E86E8365OJ2UEDO64SJ2FECSN6FECE647"
     "EC722U66U22FEEU66FEEFE5GN2SRHFE4ON2EE4CN27E46E4362SJ1FE6S62EE6E627E6721F63FE7FE2ON1EE2CN17E26E2361EE3E617E37E1CN0NE16E1360NE1NE0ME0J1BOGLU"
     "19SGKV18U18F1DU1CVU2TS5TOBTGNT3BGHLSOQV39OHKU38SHKF38E38715SGIV3DS14U3CU14F3CF16V3EV7B0JLOPQU79GJKSPQF78OJKE78CJK778678335OHIU7DO34SHIF7CS"
     "34E7CE3477C712U36U12F7EU36F7EFNLGRQSTTFF90NKORQEF8GNKCRQ7F88NK6F84NK3F8275GJISPPFFDG74OJIEFCONMEJI7FCC746FC6743FC332SHHF76S32EFES76E327FEE"
     "767FE711F33F77FFFFF50NIORPEF4GNICRP7F48NI6F44NI3F42F4172OJHEF6O72CJH7F6CNJ7F66723F6331E73E317F7E737F77F2GNHCRONF28NH6F24NH3F22F2171CJGNF3C"
     "716F36713F3330N71NF3NF18NGMF14NGJF12F1170MF1M70JF1JF0KNGBF0IF0H70BF0R0LSGAV0KU0KF0MV1LOGQU1KSGQF1KE1K70IU1MU0IF1MF3LGHQSOTF3KOHQE3KCHQ73K6"
     "3K31ISGPF3MS1IE3ME1I73M70HF1JF3NF7L0JQOPTE7KGJQCPT77K8JQ67K4JQ37K27K13IOHPE7MO3ICHP77MCJR77M63I37M31HE3JE1H77NE3J77N7NQGRTCTUNNQ8RT6NQ4RT3"
     "NQ2NQ17IGJPCPSNFMG7I8JP6FM8NR6JP3FM47I2FM27I1FM13HCHON7JC3H6FNC7J63H3FN67J3FN31GN3HN7JNFNNNP8RSMNP4RSJNP2NP17H8JOMFJ87H4JOJFJ4NPJFJ27H1FJ1"
     "3GM7HM3GJFJM7HJFJJNOKRSBNOINOH7GKJOBFHK7GIFHI7GHFHH3GB7GRFHRNOANO97GAFGQ7G9FGP0AU0AF0QSGDF0QE0Q709F0RF1QOGTE1QCGT71Q61Q30PE1RE0P71R73QGHTC"
     "OUN3Q8HT63Q4HT33Q23Q11PCGSN3RCHTN3R61P33R30ON1PN3RNJT8PUMJT4PUJJT2JT13P8HSM7R8JTMHSJ7R43P27R23P17R11OM3PM1OJ7RM3PJ7RJRUKTVBRUIRUHJSKPUBNTK"
     "JSINTIJSHNTH3OKHSB7PK3OIFRK7PI3OHFRI7PHFRH1OB3OR7PRFRRRUARU9JSANSQJS9NSP3OA7OQ3O9FPQ7OPFPPRU5JS5NSD3O57ODFOT0DE0D70TCGEN0T60T30CN0TN1T8GUM"
     "1T4GUJ1T21T10SM1TM0SJ1TJHUKOVBHUIHUH1SKGUB3TKHUR3TI1SH3TH0SB1SR3TRPVAPV9HUAJUQHU9JUP1SA3SQ1S97TQ3SP7TPPV5HU5JUD1S53SD7ST0EM0EJ0UKGFB0UI0UH"
     "0EB0URGVAGV90UA1UQ0U91UPOVL"},
};
static uint16_t word_of[3][1 << 15];  // one more than the codeword; 0: none
int apx_stacked_bars(int row, int word) {
  int bits = 0;
  for (int i = 0; i < 3; i++) {
    char d = BARS[row % 3][word * 3 + i];
    bits = bits << 5 | (d > '9' ? d - 'A' + 10 : d - '0');
  }
  return bits;
}
static void learn(void) {
  for (int c = 0; c < 3; c++)
    for (int v = 0; v < 929; v++) word_of[c][apx_stacked_bars(c, v)] = (uint16_t)(v + 1);
}

// ---- Correction, over the numbers modulo 929 ----
enum { P = 929 };
static int power(int a, int n) {
  int r = 1;
  for (; n; n >>= 1, a = a * a % P) if (n & 1) r = r * a % P;
  return r;
}
static int value_at(const int *poly, int terms, int x) {
  int v = 0;
  for (int i = terms - 1; i >= 0; i--) v = (v * x + poly[i]) % P;
  return v;
}
// `lost` words are known to be missing. Corrects in place; false when that is too much.
static bool correct(int *word, int count, int checks, const bool *missing) {
  int s[512], found[513] = {1}, last[513] = {1}, next[513], errors[513] = {0}, lost = 0;
  bool good = true;
#define SYNDROMES() for (int k = 0; k < checks; k++) { \
    int x = power(3, k + 1), v = 0; \
    for (int i = 0; i < count; i++) v = (v * x + word[i]) % P; \
    s[k] = v, good &= !v; \
  }
  SYNDROMES();
  if (good) return true;
  for (int i = 0; i < count; i++) {
    if (!missing[i]) continue;
    if (++lost > checks) return false;
    int x = power(3, count - 1 - i);
    for (int k = lost; k > 0; k--) found[k] = (found[k] + (P - x) * found[k - 1]) % P;
  }
  memcpy(last, found, sizeof last);
  int size = lost;
  for (int r = lost; r < checks; r++) {  // Berlekamp and Massey
    int d = 0;
    for (int k = 0; k <= size && k <= r; k++) d = (d + found[k] * s[r - k]) % P;
    memcpy(next, found, sizeof next);
    if (d) for (int k = 1; k <= checks; k++) next[k] = (next[k] + (P - d) * last[k - 1]) % P;
    if (d && 2 * size <= r + lost) {
      int inverse = power(d, P - 2);
      for (int k = 0; k <= checks; k++) last[k] = found[k] * inverse % P;
      size = r + 1 + lost - size;
    } else {
      memmove(last + 1, last, (size_t)checks * sizeof *last);
      last[0] = 0;
    }
    memcpy(found, next, sizeof found);
  }
  if (2 * size - lost > checks - 2) return false;  // two are kept back, against taking a wrong message for a right one
  for (int k = 0; k < checks; k++)
    for (int i = 0; i <= size && i <= k; i++) errors[k] = (errors[k] + found[i] * s[k - i]) % P;
  int slope[513] = {0}, roots = 0;
  for (int k = 1; k <= size; k++) slope[k - 1] = found[k] * k % P;
  for (int i = 0; i < count; i++) {
    int back = power(3, P - 1 - (count - 1 - i) % (P - 1));
    if (value_at(found, size + 1, back)) continue;
    int by = value_at(slope, size, back);
    if (!by) return false;
    roots++;
    word[i] = (word[i] + value_at(errors, checks, back) * power(by, P - 2)) % P;  // less what is wrong, which is the negative of this
  }
  if (roots != size) return false;
  good = true;
  SYNDROMES();
  return good;
}

// ---- The message ----
static bool is_plain(int w) { return w < 900; }
static void put(ApxCode *c, int charset, int byte) { apx_code_put(c, charset, (const uint8_t[]){(uint8_t)byte}, 1); }
bool apx_stacked_message(ApxCode *c, const int *w, int n) {
  static const char MIXED[] = "0123456789&\r\t,:#-.$/+%*=^", MARKS[] = ";<>@[\\]_`~!\r\t,:\n-.$/\"|*()?{}'";
  enum { ALPHA, LOWER, MIX, MARK };
  int charset = 0, mode = 900, set = ALPHA, shift = -1;
  for (int at = 1; at < n;) {
    int v = w[at];
    if (v == 900) mode = v, set = ALPHA, shift = -1, at++;
    else if (v == 901 || v == 902 || v == 924) mode = v, at++;
    else if (v == 913) {
      if (++at >= n || w[at] > 255) return false;
      put(c, charset, w[at++]);
    } else if (v >= 925 && v <= 927) {
      int more = v == 926 ? 2 : 1;
      if (at + more >= n) return false;
      charset = v == 927 ? w[at + 1] : v == 926 ? (w[at + 1] + 1) * 900 + w[at + 2] : 810900 + w[at + 1];
      at += 1 + more;
    } else if (v == 928) break;  // what follows says which of several codes this is
    else if (!is_plain(v)) return false;
    else if (mode == 900) {
      for (int i = 0; i < 2; i++) {
        int k = i ? v % 30 : v / 30, now = shift >= 0 ? shift : set;
        shift = -1;
        if (now == MARK) {
          if (k < 29) put(c, charset, MARKS[k]);
          else set = ALPHA;
        } else if (now == MIX) {
          if (k < 25) put(c, charset, MIXED[k]);
          else if (k == 25) set = MARK;
          else if (k == 26) put(c, charset, ' ');
          else if (k == 27) set = LOWER;
          else if (k == 28) set = ALPHA;
          else shift = MARK;
        } else if (k < 26) put(c, charset, (now == LOWER ? 'a' : 'A') + k);
        else if (k == 26) put(c, charset, ' ');
        else if (k == 27 && now == LOWER) shift = ALPHA;
        else if (k == 27) set = LOWER;
        else if (k == 28) set = MIX;
        else shift = MARK;
      }
      at++;
    } else {
      int end = at;
      while (end < n && is_plain(w[end])) end++;
      if (mode == 902) {  // up to 44 digits after a 1 in 15 words
        for (; at < end;) {
          uint8_t digit[48] = {0};
          for (int k = 0; k < 15 && at < end; k++) {
            int carry = w[at++];
            for (int i = 0; i < 48; i++) carry += digit[i] * 900, digit[i] = (uint8_t)(carry % 10), carry /= 10;
          }
          int top = 47;
          while (top > 0 && !digit[top]) top--;
          if (digit[top] != 1) return false;
          while (top-- > 0) put(c, charset, '0' + digit[top]);
        }
      } else {  // six bytes in five words; after 901 the last ones stand alone
        while (at < end) {
          if (end - at < 5 || (mode == 901 && end - at == 5)) {
            if (mode == 924 || w[at] > 255) return false;
            put(c, charset, w[at++]);
            continue;
          }
          uint64_t all = 0;
          for (int k = 0; k < 5; k++) all = all * 900 + (uint64_t)w[at++];
          if (all >> 48) return false;
          for (int k = 5; k >= 0; k--) put(c, charset, (int)(all >> 8 * k & 255));
        }
      }
    }
  }
  return c->length > 0;
}

// ---- The picture ----
static ApxDot between(ApxDot a, ApxDot b, double t) { return (ApxDot){a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t}; }
static double far(ApxDot a, ApxDot b) { return hypot(b.x - a.x, b.y - a.y); }
// Where the line through `a` and `b` crosses the one through `p` and `q`.
static ApxDot meet(ApxDot a, ApxDot b, ApxDot p, ApxDot q) {
  double x = q.x - p.x, y = q.y - p.y, cross = (b.x - a.x) * y - (b.y - a.y) * x;
  return cross ? between(a, b, ((p.x - a.x) * y - (p.y - a.y) * x) / cross) : b;
}
// Where the colour changes on the way from `a` to `b`, in pixels from there: first to dark.
static int edges(const ApxScan *s, ApxDot a, ApxDot b, double *edge, int most) {
  double length = far(a, b), step = 0.25;
  int n = 0;
  float was = apx_scan_at(s, a.x, a.y);
  if (was > 0) return 0;
  for (double d = step; d <= length && n < most; d += step) {
    ApxDot p = between(a, b, d / length);
    float now = apx_scan_at(s, p.x, p.y);
    if ((now > 0) != (was > 0)) edge[n++] = d - step * (double)(now / (now - was));
    was = now;
  }
  return n;
}
static bool like(const double *edge, const char *widths, int n, int total) {
  double one = (edge[n] - edge[0]) / total;
  for (int i = 0; i < n; i++) if (fabs(edge[i + 1] - edge[i] - (widths[i] - '0') * one) > 0.6 * one + 0.2) return false;
  return true;
}

// A tall bar among the shapes: the first of a code, or the one that its last pattern begins with.
void apx_stacked_bar(ApxStacked *k, const ApxScan *s, const ApxDot *hull, int m) {
  if (m != 4) return;
  for (int i = 0; i < 4; i++) {  // clockwise as one sees it: the left side goes up
    ApxDot low = hull[i], high = hull[(i + 1) % 4], high2 = hull[(i + 2) % 4], low2 = hull[(i + 3) % 4];
    double tall = far(low, high), wide = far(high, high2), wide2 = far(low, low2);
    if (tall < 7 || wide < 4 || tall < wide * 0.9 || fmax(wide, wide2) > 1.5 * fmin(wide, wide2)) continue;
    ApxBar bar = {.last = false};
    int firsts = 0, lasts = 0, n = 0;
    double one = 0;
    ApxDot top = {0, 0}, foot = {0, 0};  // where the pattern ends on the right, on the first line that shows it and on the last
    for (int j = 1; j < 8; j++) {
      ApxDot a = between(high, low, j / 8.0), b = between(high2, low2, j / 8.0), out = between(a, b, -0.12), end = between(a, b, 3.1);
      double edge[10];
      int got = edges(s, out, end, edge, 10);
      bool first = got >= 9 && like(edge, "81111113", 8, 17), last = got >= 10 && like(edge, "711311121", 9, 18);
      if (first || last) one += first ? (edge[8] - edge[0]) / 17 : (edge[9] - edge[0]) / 18, n++;
      if (last) {
        foot = between(out, end, edge[9] / far(out, end));
        if (!lasts) top = foot;
      }
      firsts += first, lasts += last;
    }
    if (firsts < 4 && lasts < 4) continue;
    bar.last = lasts > firsts, one /= n;
    bar.high = high, bar.low = low;
    double all = (wide + wide2) / 2;
    bar.right = (ApxDot){(high2.x - high.x + low2.x - low.x) / 2 / all * one, (high2.y - high.y + low2.y - low.y) / 2 / all * one};
    if (bar.last) bar.high2 = top, bar.low2 = foot;
    if (k->count == k->room) {
      k->bar = realloc(k->bar, (size_t)(k->room = k->room * 2 + 16) * sizeof *k->bar);
      if (!k->bar) abort();
    }
    k->bar[k->count++] = bar;
    return;
  }
}

// Seen aslant, places in the code do not lie evenly: `part` of a side, which `grow` times as large at its end, is where in the picture?
static double aslant(double part, double grow) { return part / (part + grow * (1 - part)); }
typedef struct { int line, column, cluster, word; } Seen;
static int most_of(const int *votes, int n) {
  int best = 0;
  for (int i = 1; i < n; i++) if (votes[i] > votes[best]) best = i;
  return votes[best] ? best : -1;
}
// What stands between the two bars, when it has `columns` columns of data.
static bool read_between(ApxScan *s, const ApxBar *first, const ApxBar *last, int columns) {
  ApxDot corner[4] = {first->high, meet(first->high, last->high, last->high2, last->low2), meet(first->low, last->low, last->high2, last->low2), first->low};
  double grow = far(corner[1], corner[2]) / far(corner[0], corner[3]), fall = far(corner[3], corner[2]) / far(corner[0], corner[1]);
  int modules = 17 * columns + 69, lines = (int)fmin(540, fmax(24, 2 * fmax(far(corner[0], corner[3]), far(corner[1], corner[2]))));
  int room = lines * (columns + 2), n = 0, most = 8 * (columns + 4) + 40;
  Seen *seen = malloc((size_t)room * sizeof *seen);
  double *edge = malloc((size_t)most * sizeof *edge);
  if (!seen || !edge) abort();
  int rows3[30] = {0}, left[90] = {0}, wide[30] = {0};  // what the words beside the data say: rows, level of correction, columns
  for (int l = 0; l < lines; l++) {
    double t = aslant((l + 0.5) / lines, fall);
    ApxDot a = between(corner[0], corner[3], t), b = between(corner[1], corner[2], t);
    double length = far(a, b), before = length / modules * 1.5;
    ApxDot out = {a.x - (b.x - a.x) / modules * 1.5, a.y - (b.y - a.y) / modules * 1.5}, end = {b.x + (b.x - a.x) / modules, b.y + (b.y - a.y) / modules};
    int got = edges(s, out, end, edge, most), at = 0;
    double shift = 0;  // how far the words lie from where they should be
    for (int c = 0; c < columns + 2; c++) {
      double begin = aslant(17.0 * (c + 1) / modules, grow) * length, one = (aslant(17.0 * (c + 2) / modules, grow) * length - begin) / 17;
      double from = before + begin + shift;
      while (at < got && edge[at] < from - one * 0.5 - 0.5) at++;
      if (at & 1) at++;  // every word begins with a bar
      if (at + 8 >= got) break;
      if (fabs(edge[at] - from) > one * 1.5 + 0.5) continue;
      double wide_ = edge[at + 8] - edge[at];
      if (fabs(wide_ - 17 * one) > 1.6 * one + 0.5) continue;
      // The widths of a bar and the gap beside it together, which a spread of the ink leaves alone, say the word; here each edge goes to the nearest place.
      int place[9], widths[8], bits = 0;
      for (int i = 0; i <= 8; i++) place[i] = (int)lround((edge[at + i] - edge[at]) * 17 / wide_);
      bool good = true;
      for (int i = 0; i < 8; i++) widths[i] = place[i + 1] - place[i], good &= widths[i] >= 1 && widths[i] <= 6;
      if (!good) continue;
      for (int i = 0; i < 8; i++) for (int j = 0; j < widths[i]; j++) bits = bits << 1 | !(i & 1);
      int kind = (widths[0] - widths[2] + widths[4] - widths[6] + 9) % 9, word = kind % 3 ? 0 : word_of[kind / 3][bits >> 1 & 0x7FFF];
      if (!word) continue;
      shift += (edge[at] - from) * 0.7;
      seen[n++] = (Seen){l, c, kind / 3, word - 1};
      if (c && c <= columns) continue;
      int what = (kind / 3 + (c ? 2 : 0)) % 3, value = (word - 1) % 30;  // the words on the right say the same, a row later
      if (what == 0) rows3[value]++;
      else if (what == 1) left[value]++;
      else wide[value]++;
    }
  }
  int a = most_of(rows3, 30), b = most_of(left, 30), c = most_of(wide, 30), rows = a * 3 + b % 3 + 1, checks = 2 << b / 3, count = rows * columns;
  bool good = a >= 0 && b >= 0 && c + 1 == columns && b / 3 <= 8 && rows >= 3 && rows <= 90 && count > checks && count <= 928;
  if (good) {
    int *word = calloc((size_t)count, sizeof *word), *votes = calloc((size_t)count, sizeof *votes);
    bool *missing = calloc((size_t)count, sizeof *missing);
    if (!word || !votes || !missing) abort();
    for (int i = 0; i < n; i++) {  // the majority: a word against all others
      const Seen *w = &seen[i];
      if (!w->column || w->column > columns) continue;
      double where = (w->line + 0.5) / lines * rows - 0.5;
      int row = (int)lround((where - w->cluster) / 3) * 3 + w->cluster;
      if (row < 0 || row >= rows || fabs(row - where) > 1.2) continue;
      int at = row * columns + w->column - 1;
      if (word[at] == w->word) votes[at]++;
      else if (!votes[at]) word[at] = w->word, votes[at] = 1;
      else votes[at]--;
    }
    for (int i = 0; i < count; i++) missing[i] = !votes[i], word[i] = missing[i] ? 0 : word[i];
    good = correct(word, count, checks, missing) && word[0] >= 1 && word[0] <= count - checks;
    ApxCode *code = calloc(1, sizeof *code);
    if (!code) abort();
    if (good && (good = apx_stacked_message(code, word, word[0]))) {
      code->kind = APX_CODE_PDF417, code->rows = rows, code->columns = columns;
      code->word_count = (size_t)word[0] * 2;
      code->words = malloc(code->word_count);
      if (!code->words) abort();
      for (int i = 0; i < word[0]; i++) code->words[2 * i] = (uint8_t)(word[i] >> 8), code->words[2 * i + 1] = (uint8_t)word[i];
      memcpy(code->corner, corner, sizeof corner);
      apx_scan_add(s, code);
    } else apx_codes_free(code);
    free(word), free(votes), free(missing);
  }
  free(seen), free(edge);
  return good;
}

void apx_stacked_read(ApxStacked *k, ApxScan *s) {  // every first bar with the nearest last one that fits it
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, learn);
  for (int i = 0; i < k->count; i++) {
    const ApxBar *a = &k->bar[i], *best = NULL;
    if (a->last) continue;
    double one = hypot(a->right.x, a->right.y), tall = far(a->high, a->low), near = INFINITY;
    for (int j = 0; j < k->count; j++) {
      const ApxBar *b = &k->bar[j];
      double x = b->high.x - a->high.x, y = b->high.y - a->high.y, other = hypot(b->right.x, b->right.y);
      double along = (x * a->right.x + y * a->right.y) / one, beside = (x * a->right.y - y * a->right.x) / one, tall2 = far(b->high, b->low);
      if (!b->last || along < 40 * fmin(one, other) || along >= near || fabs(beside) > along * 0.35 + tall * 0.2) continue;
      if (a->right.x * b->right.x + a->right.y * b->right.y < 0.9 * one * other || fmax(one, other) > 2.2 * fmin(one, other) || fmax(tall, tall2) > 1.6 * fmin(tall, tall2)) continue;
      near = along, best = b;
    }
    if (!best) continue;
    double one2 = hypot(best->right.x, best->right.y);
    int about = (int)lround(((near + 18 * one2) / sqrt(one * one2) - 69) / 17);
    for (int d = 0; d < 5; d++) {
      int columns = about + (d & 1 ? -1 : 1) * ((d + 1) / 2);
      if (columns >= 1 && columns <= 30 && read_between(s, a, best, columns)) break;
    }
  }
  free(k->bar);
  *k = (ApxStacked){0};
}
