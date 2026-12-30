#!/bin/bash
#
#    Copyright 2025 Niclas Hedhman
#
#    Licensed under the Apache License, Version 2.0 (the "License");
#    you may not use this file except in compliance with the License.
#    You may obtain a copy of the License at
#
#        http://www.apache.org/licenses/LICENSE-2.0
#
#    Unless required by applicable law or agreed to in writing, software
#    distributed under the License is distributed on an "AS IS" BASIS,
#    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#    See the License for the specific language governing permissions and
#    limitations under the License.

NAME=`basename $PWD`
REV_PRO=`cat *.kicad_pro | grep \"REVISION\" | sed 's/.*: \"//' | sed 's/\".*//'`
# Handle legacy where REVISION in page settings were used.
if [ -z "$REV_PRO" ] ; then
  PCB_REV=`grep '(rev' $NAME.kicad_pcb | sed 's/.*rev "//' | sed 's/".*//'`
  SCH_REV=`grep '(rev' $NAME.kicad_sch | sed 's/.*rev "//' | sed 's/".*//'`
  if [ "$SCH_REV" != "$PCB_REV" ] ; then
    echo "Revision is not set equal in PCB ($PCB_REV) and Schematics ($SCH_REV)"
    exit
  fi
  REVISION=rev_$PCB_REV
else
  REVISION=rev_$REV_PRO
fi
echo $PCB_REV
echo $SCH_REV

# KiCad variants, one name per line. Empty if the project only has "<default>".
VARIANTS=`jq -r '.schematic.variants // [] | .[].name | select(. != "<default>")' "$NAME.kicad_pro"`
if [ "$?" != 0 ] ; then
  echo "Unable to read the variants from $NAME.kicad_pro. Is 'jq' installed?"
  exit 1
fi

if [ -d $REVISION ] ; then
  echo "$REVISION already exists. Manually remove directory if regenerating the outputs."
  exit
else
  echo "Creating $REVISION"
  mkdir $REVISION
fi

CURRENT_DATE=$(date +%Y-%m-%d)
sed -i "s/\"DATE\": \".*\"/\"DATE\": \"$CURRENT_DATE\"/" "$NAME.kicad_pro"
sed -i "s/[(]date \".*\"/(date \"$CURRENT_DATE\"/" "$NAME.kicad_sch"
sed -i "s/[(]date \".*\"/(date \"$CURRENT_DATE\"/" "$NAME.kicad_pcb"

declare -A finish_map
finish_map["None"]="HASL"
finish_map["Not Specified"]="HASL"
finish_map["ENIG"]="ENIG"
finish_map["ENEPIG"]="ENIG"
finish_map["HAL SnPb"]="HASL"
finish_map["HAL lead-free"]="LeadFree HASL"
finish_map["Hard Gold"]="ENIG"
finish_map["Immersion tin"]="HASL"
finish_map["Immersion nickel"]="ENIG"
finish_map["Immersion silver"]="ENIG"
finish_map["Immersion gold"]="ENIG"
finish_map["HT_OSP"]="ENIG"
finish_map["OSP"]="ENIG"
finish_map["User defined"]="ENIG"

# Usage: generate <output directory> [variant]
# Generates all the output files into the directory, for the given variant or
# for the default variant if none is given.
generate() {
  local OUT=$1
  local VARIANT_ARGS=()
  if [ -n "$2" ] ; then
    VARIANT_ARGS=(--variant "$2")
  fi

  PDF_SCH=$OUT/$NAME-$REVISION-schematics.pdf
  SVG_SCH=$OUT
  PDF_PCB=$OUT/$NAME-$REVISION-pcb
  PDF_PCBFULL=$OUT/$NAME-$REVISION-pcb-full.pdf
  PDF_PCBCUSTOMER=$OUT/$NAME-$REVISION-pcb.pdf
  BOM=$OUT/$NAME-$REVISION-bom.csv
  DRC_OUT=$OUT/$NAME-$REVISION-drc
  ERC_OUT=$OUT/$NAME-$REVISION-erc
  PROD_SPEC=$OUT/$NAME-prodspec.csv
  RENDER1=$OUT/${NAME}-${REVISION}_top_render.png
  RENDER2=$OUT/${NAME}-${REVISION}_top_left_render.png
  RENDER3=$OUT/${NAME}-${REVISION}_top_right_render.png
  RENDER4=$OUT/${NAME}-${REVISION}_bot_render.png
  RENDER5=$OUT/${NAME}-${REVISION}_bot_left_render.png
  RENDER6=$OUT/${NAME}-${REVISION}_bot_right_render.png

  echo -n "Running ERC check..."
  kicad-cli sch erc --output $ERC_OUT.txt --severity-error --severity-warning --exit-code-violations $NAME.kicad_sch
  if [ "$?" != 0 ] ; then
    echo "ERC check failed."
    exit 1
  fi
  kicad-cli sch erc --output $ERC_OUT.json --format json --severity-all $NAME.kicad_sch

  echo -n "Running DRC check..."
  kicad-cli pcb drc --output $DRC_OUT.txt --severity-error --severity-warning --exit-code-violations $NAME.kicad_pcb
  if [ "$?" != 0 ] ; then
    echo "DRC check failed."
    exit 1
  fi
  kicad-cli pcb drc --output $DRC_OUT.json --format json --severity-all $NAME.kicad_pcb

  echo "DRC check... Ok"

  echo "Name,Value" >$PROD_SPEC
  echo -n "Color," >>$PROD_SPEC
  grep -A2 "layer...\.Mask" $NAME.kicad_pcb | grep color | head -1 | sed 's/.*color "//' | sed 's/")//'  >>$PROD_SPEC
  echo -n "Thickness," >>$PROD_SPEC
  grep "thickness" $NAME.kicad_pcb | head -1 | sed 's/.*.thickness //' | sed 's/)//' >>$PROD_SPEC
  echo -n "Finish," >>$PROD_SPEC
  FINISH=`grep "copper_finish" $NAME.kicad_pcb | sed s'/.*copper_finish "//' | sed 's/")//'`
  echo $FINISH
  echo "${finish_map[${FINISH}]}" >>$PROD_SPEC
  echo "Mark, 2D barcode & Number | QR Code | ${NAME}_0001 | 10*10mm" >>$PROD_SPEC
  echo -n "Min hole size," >>$PROD_SPEC
  grep drill $NAME.kicad_pcb | grep -v drillshape | sed 's/^[[:space:]]*(drill //' | sed 's/)//' | sort -u | head -1 >>$PROD_SPEC

  kicad-cli pcb export gerbers "${VARIANT_ARGS[@]}" --output $OUT/ --use-drill-file-origin --no-protel-ext $NAME.kicad_pcb


  # Remove unwanted layers
  rm $OUT/$NAME-F_Adhesive.gbr 2>/dev/null
  rm $OUT/$NAME-B_Adhesive.gbr 2>/dev/null
  rm $OUT/$NAME-User_Comments.gbr 2>/dev/null
  rm $OUT/$NAME-User_Eco1.gbr 2>/dev/null
  rm $OUT/$NAME-User_Eco2.gbr 2>/dev/null
  rm $OUT/$NAME-Margin.gbr 2>/dev/null
  rm $OUT/$NAME-F_Courtyard.gbr 2>/dev/null
  rm $OUT/$NAME-B_Courtyard.gbr 2>/dev/null
  rm $OUT/$NAME-F_Fab.gbr 2>/dev/null
  rm $OUT/$NAME-B_Fab.gbr 2>/dev/null
  rm `ls $OUT/*.gbr | grep "User_[0-9]+*"` 2>/dev/null

  kicad-cli pcb export drill --output $OUT/ --drill-origin plot $NAME.kicad_pcb

  # Zip gerber and drill files
  (cd $OUT && zip $NAME-$REVISION-gerber.zip *)

  LAYERS=""
  for FILE in $OUT/*.gbr ; do
    LAYERS="$LAYERS "`basename $FILE | sed "s/$NAME-//" | sed "s/\\.gbr//" | sed "s/_/./"`
  done

  for LAYER in $LAYERS ; do
    echo "Creating PDF for layer $LAYER"
    kicad-cli pcb export pdf "${VARIANT_ARGS[@]}" --output ${PDF_PCB}.$LAYER.pdf --layers $LAYER --common-layers="Edge.Cuts" --black-and-white --include-border-title $NAME.kicad_pcb
  done

  pdfunite $OUT/*.pdf $PDF_PCBFULL
  pdfunite ${PDF_PCB}.B.Cu.pdf ${PDF_PCB}.B.Silkscreen.pdf ${PDF_PCB}.Edge.Cuts.pdf ${PDF_PCB}.F.Cu.pdf ${PDF_PCB}.F.Silkscreen.pdf ${PDF_PCB}.User.Drawings.pdf $PDF_PCBCUSTOMER

  echo "Removing temporary PDF files for each layer"
  for LAYER in $LAYERS ; do
    rm ${PDF_PCB}.$LAYER.pdf
  done

  if [ -f $OUT/$NAME-F_Coating.gbr ] ; then
    kicad-cli pcb export pdf "${VARIANT_ARGS[@]}" --output ${PDF_PCB}.F.Coating.pdf --layers "Edge.Cuts,F.Cu,F.Coating" --drill-shape-opt 0 --mode-single --theme "JLCPCB Order" $NAME.kicad_pcb
  fi

  if [ -f $OUT/$NAME-B_Coating.gbr ] ; then
    kicad-cli pcb export pdf "${VARIANT_ARGS[@]}" --output ${PDF_PCB}.B.Coating.pdf --layers "Edge.Cuts,B.Cu,B.Coating" --drill-shape-opt 0 --mode-single --theme "JLCPCB Order" --mirror $NAME.kicad_pcb
  fi

  kicad-cli pcb export odb "${VARIANT_ARGS[@]}" --output $OUT/$NAME-$REVISION-odb+.zip $NAME.kicad_pcb

  kicad-cli pcb export pos "${VARIANT_ARGS[@]}" --output $OUT/$NAME-$REVISION-pos.csv --format csv --units mm --use-drill-file-origin --exclude-dnp $NAME.kicad_pcb
  sed -i.bak "1 s/.*/Designator,Val,Package,MidX,MidY,Rotation,Layer/" $OUT/$NAME-$REVISION-pos.csv
  rm $OUT/*.csv.bak

  if [ ".$GEN_3D" = "." ] ; then
    GEN_3D="STEP"
  fi

  if [ ".$GEN_3D" = ".STEP" ] ; then
    kicad-cli pcb export step "${VARIANT_ARGS[@]}" --output $OUT/$NAME-$REVISION-3d.step --force --drill-origin --no-dnp $NAME.kicad_pcb
  fi

  if [ ".$GEN_3D" = ".GLB" ] ; then
    kicad-cli pcb export glb "${VARIANT_ARGS[@]}" --output $OUT/$NAME-$REVISION-3d.glb --force --drill-origin --no-dnp $NAME.kicad_pcb
  fi

  kicad-cli sch export pdf "${VARIANT_ARGS[@]}" --no-background-color --output $PDF_SCH $NAME.kicad_sch
  # kicad-cli writes one SVG per sheet. A single page goes into $OUT as
  # before; several pages go together into $OUT/$NAME-$REVISION-svgs/.
  SVG_TMP=$OUT/.svg-export
  mkdir -p "$SVG_TMP"
  kicad-cli sch export svg "${VARIANT_ARGS[@]}" --no-background-color --output "$SVG_TMP" $NAME.kicad_sch
  SVG_COUNT=`ls "$SVG_TMP"/*.svg 2>/dev/null | wc -l`
  if [ "$SVG_COUNT" -gt 1 ] ; then
    mv "$SVG_TMP" "$SVG_SCH/$NAME-$REVISION-svgs"
    echo "Schematics: $SVG_COUNT pages in $SVG_SCH/$NAME-$REVISION-svgs/"
  else
    mv "$SVG_TMP"/*.svg "$SVG_SCH"/ 2>/dev/null
    rmdir "$SVG_TMP"
  fi


  kicad-cli sch export bom "${VARIANT_ARGS[@]}" --output $BOM --fields='Reference,${QUANTITY},Value,Footprint,LCSC,MF,MPN' --labels='Designator,Qty,Value,Footprint,LCSC,MF,MPN'  --exclude-dnp --group-by='Value,Footprint,LCSC' --ref-range-delimiter ""  $NAME.kicad_sch

  kicad-cli pcb render "${VARIANT_ARGS[@]}" --use-board-stackup-colors --width=1920 --height=1080 --quality=high --light-side="0.5" --perspective --side=top --rotate="0,0,0" --output=$RENDER1 $NAME.kicad_pcb
  kicad-cli pcb render "${VARIANT_ARGS[@]}" --use-board-stackup-colors --width=1920 --height=1080 --quality=high --light-side="0.5" --perspective --side=top --rotate="330,0,30" --output=$RENDER2 $NAME.kicad_pcb
  kicad-cli pcb render "${VARIANT_ARGS[@]}" --use-board-stackup-colors --width=1920 --height=1080 --quality=high --light-side="0.5" --perspective --side=top --rotate="330,0,330" --output=$RENDER3 $NAME.kicad_pcb
  kicad-cli pcb render "${VARIANT_ARGS[@]}" --use-board-stackup-colors --width=1920 --height=1080 --quality=high --light-side="0.5" --perspective --side=top --rotate="180,0,180" --output=$RENDER4 $NAME.kicad_pcb
  kicad-cli pcb render "${VARIANT_ARGS[@]}" --use-board-stackup-colors --width=1920 --height=1080 --quality=high --light-side="0.5" --perspective --side=bottom --rotate="330,0,30" --output=$RENDER5 $NAME.kicad_pcb
  kicad-cli pcb render "${VARIANT_ARGS[@]}" --use-board-stackup-colors --width=1920 --height=1080 --quality=high --light-side="0.5" --perspective --side=bottom --rotate="330,0,330" --output=$RENDER6 $NAME.kicad_pcb


  echo "See $PROD_SPEC for production settings." >>$OUT/README.txt
}

if [ -z "$VARIANTS" ] ; then
  generate $REVISION
else
  # Each variant gets a complete set of files in $REVISION/$VARIANT/
  mapfile -t VARIANT_LIST <<< "$VARIANTS"
  for VARIANT in "${VARIANT_LIST[@]}" ; do
    # Spaces and slashes are not wanted in directory names.
    VARIANT_DIR=$REVISION/${VARIANT//[ \/]/_}
    echo "Generating variant $VARIANT in $VARIANT_DIR"
    mkdir "$VARIANT_DIR" || exit 1
    generate "$VARIANT_DIR" "$VARIANT"
  done
fi
