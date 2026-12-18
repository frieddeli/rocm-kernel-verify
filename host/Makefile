# Build the capture library. It needs the HIP headers, not a GPU.
ROCM ?= /opt/rocm
CXX  ?= g++
WARN ?= -Wall -Wextra
CXXFLAGS ?= -O2 -fPIC -std=c++17 $(WARN) -I$(ROCM)/include \
            -D__HIP_PLATFORM_AMD__

librkv_capture.so: rkv_capture.cpp
	$(CXX) $(CXXFLAGS) -shared -o $@ $< -ldl

# Compile against a stub of the HIP declarations, for a machine with no
# ROCm. It proves the file still compiles; it cannot be run.
check:
	$(CXX) -O2 -fPIC -std=c++17 $(WARN) -Itest/hip_stub \
	    -shared -o /tmp/librkv_capture_check.so rkv_capture.cpp -ldl
	@echo "rkv_capture.cpp compiles clean"

clean:
	rm -f librkv_capture.so

.PHONY: check clean
