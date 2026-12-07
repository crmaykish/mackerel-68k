echo "Installing required packages for Mackerel-68k build tools"

sudo apt-get update
sudo apt-get install -y \
	build-essential flex bison libgmp3-dev libmpc-dev libmpfr-dev texinfo wget libncurses-dev bc unzip git rsync \
	autoconf automake libtool libtool-bin gawk help2man xz-utils \
	file bzip2 bsdextrautils \
	genromfs \
	dosfstools e2fsprogs parted mtools fakeroot \
	python3 \
	lrzsz

echo "Done!"
