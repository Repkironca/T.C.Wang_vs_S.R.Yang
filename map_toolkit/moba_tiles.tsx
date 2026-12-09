<?xml version="1.0" encoding="UTF-8"?>
<tileset version="1.10" tiledversion="1.10.2" name="moba_tiles" tilewidth="16" tileheight="16" tilecount="16" columns="4">
 <image source="moba_tiles.png" width="64" height="64"/>
 <tile id="0">
  <properties>
   <property name="name" value="VOID"/>
   <property name="blocked" type="bool" value="true"/>
   <property name="bullet_block" type="bool" value="true"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
 <tile id="1">
  <properties>
   <property name="name" value="LANE_L"/>
   <property name="blocked" type="bool" value="false"/>
   <property name="bullet_block" type="bool" value="false"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
 <tile id="2">
  <properties>
   <property name="name" value="LANE_R"/>
   <property name="blocked" type="bool" value="false"/>
   <property name="bullet_block" type="bool" value="false"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
 <tile id="3">
  <properties>
   <property name="name" value="MID"/>
   <property name="blocked" type="bool" value="false"/>
   <property name="bullet_block" type="bool" value="false"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
 <tile id="4">
  <properties>
   <property name="name" value="BASE"/>
   <property name="blocked" type="bool" value="false"/>
   <property name="bullet_block" type="bool" value="false"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
 <tile id="5">
  <properties>
   <property name="name" value="SPRING"/>
   <property name="blocked" type="bool" value="false"/>
   <property name="bullet_block" type="bool" value="false"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="true"/>
  </properties>
 </tile>
 <tile id="6">
  <properties>
   <property name="name" value="STONE"/>
   <property name="blocked" type="bool" value="true"/>
   <property name="bullet_block" type="bool" value="true"/>
   <property name="bush" type="bool" value="false"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
 <tile id="7">
  <properties>
   <property name="name" value="BUSH"/>
   <property name="blocked" type="bool" value="false"/>
   <property name="bullet_block" type="bool" value="false"/>
   <property name="bush" type="bool" value="true"/>
   <property name="heal" type="bool" value="false"/>
  </properties>
 </tile>
</tileset>
