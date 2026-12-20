#----------------------------------------------------------------
# Generated CMake target import file for configuration "Release".
#----------------------------------------------------------------

# Commands may need to know the format version.
set(CMAKE_IMPORT_FILE_VERSION 1)

# Import target "drdynvc-client" for configuration "Release"
set_property(TARGET drdynvc-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(drdynvc-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libdrdynvc-client.a"
  )

list(APPEND _cmake_import_check_targets drdynvc-client )
list(APPEND _cmake_import_check_files_for_drdynvc-client "${_IMPORT_PREFIX}/lib/freerdp2/libdrdynvc-client.a" )

# Import target "remdesk-client" for configuration "Release"
set_property(TARGET remdesk-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(remdesk-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libremdesk-client.a"
  )

list(APPEND _cmake_import_check_targets remdesk-client )
list(APPEND _cmake_import_check_files_for_remdesk-client "${_IMPORT_PREFIX}/lib/freerdp2/libremdesk-client.a" )

# Import target "rdpgfx-client" for configuration "Release"
set_property(TARGET rdpgfx-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(rdpgfx-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr;freerdp"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/librdpgfx-client.a"
  )

list(APPEND _cmake_import_check_targets rdpgfx-client )
list(APPEND _cmake_import_check_files_for_rdpgfx-client "${_IMPORT_PREFIX}/lib/freerdp2/librdpgfx-client.a" )

# Import target "rdpei-client" for configuration "Release"
set_property(TARGET rdpei-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(rdpei-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr;freerdp"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/librdpei-client.a"
  )

list(APPEND _cmake_import_check_targets rdpei-client )
list(APPEND _cmake_import_check_files_for_rdpei-client "${_IMPORT_PREFIX}/lib/freerdp2/librdpei-client.a" )

# Import target "rdpdr-client" for configuration "Release"
set_property(TARGET rdpdr-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(rdpdr-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr;freerdp"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/librdpdr-client.a"
  )

list(APPEND _cmake_import_check_targets rdpdr-client )
list(APPEND _cmake_import_check_files_for_rdpdr-client "${_IMPORT_PREFIX}/lib/freerdp2/librdpdr-client.a" )

# Import target "rdp2tcp-client" for configuration "Release"
set_property(TARGET rdp2tcp-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(rdp2tcp-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr;freerdp"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/librdp2tcp-client.a"
  )

list(APPEND _cmake_import_check_targets rdp2tcp-client )
list(APPEND _cmake_import_check_files_for_rdp2tcp-client "${_IMPORT_PREFIX}/lib/freerdp2/librdp2tcp-client.a" )

# Import target "rail-client" for configuration "Release"
set_property(TARGET rail-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(rail-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "freerdp"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/librail-client.a"
  )

list(APPEND _cmake_import_check_targets rail-client )
list(APPEND _cmake_import_check_files_for_rail-client "${_IMPORT_PREFIX}/lib/freerdp2/librail-client.a" )

# Import target "geometry-client" for configuration "Release"
set_property(TARGET geometry-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(geometry-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr;freerdp-client"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libgeometry-client.a"
  )

list(APPEND _cmake_import_check_targets geometry-client )
list(APPEND _cmake_import_check_files_for_geometry-client "${_IMPORT_PREFIX}/lib/freerdp2/libgeometry-client.a" )

# Import target "encomsp-client" for configuration "Release"
set_property(TARGET encomsp-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(encomsp-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libencomsp-client.a"
  )

list(APPEND _cmake_import_check_targets encomsp-client )
list(APPEND _cmake_import_check_files_for_encomsp-client "${_IMPORT_PREFIX}/lib/freerdp2/libencomsp-client.a" )

# Import target "echo-client" for configuration "Release"
set_property(TARGET echo-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(echo-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libecho-client.a"
  )

list(APPEND _cmake_import_check_targets echo-client )
list(APPEND _cmake_import_check_files_for_echo-client "${_IMPORT_PREFIX}/lib/freerdp2/libecho-client.a" )

# Import target "disp-client" for configuration "Release"
set_property(TARGET disp-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(disp-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libdisp-client.a"
  )

list(APPEND _cmake_import_check_targets disp-client )
list(APPEND _cmake_import_check_files_for_disp-client "${_IMPORT_PREFIX}/lib/freerdp2/libdisp-client.a" )

# Import target "cliprdr-client" for configuration "Release"
set_property(TARGET cliprdr-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(cliprdr-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libcliprdr-client.a"
  )

list(APPEND _cmake_import_check_targets cliprdr-client )
list(APPEND _cmake_import_check_files_for_cliprdr-client "${_IMPORT_PREFIX}/lib/freerdp2/libcliprdr-client.a" )

# Import target "ainput-client" for configuration "Release"
set_property(TARGET ainput-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(ainput-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LINK_INTERFACE_LIBRARIES_RELEASE "winpr"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/freerdp2/libainput-client.a"
  )

list(APPEND _cmake_import_check_targets ainput-client )
list(APPEND _cmake_import_check_files_for_ainput-client "${_IMPORT_PREFIX}/lib/freerdp2/libainput-client.a" )

# Import target "freerdp-client" for configuration "Release"
set_property(TARGET freerdp-client APPEND PROPERTY IMPORTED_CONFIGURATIONS RELEASE)
set_target_properties(freerdp-client PROPERTIES
  IMPORTED_LINK_INTERFACE_LANGUAGES_RELEASE "C"
  IMPORTED_LOCATION_RELEASE "${_IMPORT_PREFIX}/lib/libfreerdp-client2.a"
  )

list(APPEND _cmake_import_check_targets freerdp-client )
list(APPEND _cmake_import_check_files_for_freerdp-client "${_IMPORT_PREFIX}/lib/libfreerdp-client2.a" )

# Commands beyond this point should not need to know the version.
set(CMAKE_IMPORT_FILE_VERSION)
