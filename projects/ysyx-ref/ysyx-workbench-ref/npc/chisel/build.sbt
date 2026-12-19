ThisBuild / scalaVersion := "2.13.18"
libraryDependencies += "org.chipsalliance" %% "chisel" % "7.16.0"
addCompilerPlugin("org.chipsalliance" % "chisel-plugin" % "7.16.0" cross CrossVersion.full)
