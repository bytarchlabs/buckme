class Atm {
  final String name;
  final String branch;
  final double lat;
  final double lng;
  final String address;

  const Atm({
    required this.name,
    required this.branch,
    required this.lat,
    required this.lng,
    required this.address,
  });
}

/// Belize Bank ATM network (nationwide). Coordinates from Belize Bank branch-contacts page.
const List<Atm> belizeBankAtms = [
  // Caye Caulker
  Atm(name: 'Caye Caulker Belize Bank Branch', branch: 'Caye Caulker', lat: 17.7416, lng: -88.0267, address: 'Chapoose Street, Caye Caulker'),
  // Corozal
  Atm(name: 'Corozal Belize Bank Branch', branch: 'Corozal', lat: 18.3922, lng: -88.3864, address: 'Cor. 5th Avenue & 1st Street North, Corozal Town'),
  Atm(name: 'One Mall ATM', branch: 'Corozal', lat: 18.3922, lng: -88.3864, address: 'One Mall, Corozal'),
  // Orange Walk
  Atm(name: 'Orange Walk Belize Bank Branch', branch: 'Orange Walk', lat: 18.0804, lng: -88.5592, address: '34 Main/Park Street, Orange Walk Town'),
  Atm(name: 'Shell One Stop ATM', branch: 'Orange Walk', lat: 18.0804, lng: -88.5592, address: 'Shell One Stop, Orange Walk'),
  Atm(name: 'Trial Farm Village ATM', branch: 'Orange Walk', lat: 18.1000, lng: -88.5700, address: 'Trial Farm Village, Orange Walk'),
  // San Pedro
  Atm(name: 'San Pedro Belize Bank Branch', branch: 'San Pedro', lat: 17.9180, lng: -87.9635, address: 'Barrier Reef Drive, San Pedro Town'),
  Atm(name: 'Super Buy Supermarket ATM', branch: 'San Pedro', lat: 17.9180, lng: -87.9635, address: 'Super Buy Supermarket, San Pedro'),
  Atm(name: 'San Cas Plaza ATM', branch: 'San Pedro', lat: 17.9180, lng: -87.9635, address: 'San Cas Plaza, San Pedro'),
  Atm(name: 'Beach Basket ATM', branch: 'San Pedro', lat: 17.9180, lng: -87.9635, address: 'Beach Basket, San Pedro'),
  Atm(name: 'Alaia Resort ATM', branch: 'San Pedro', lat: 17.9180, lng: -87.9635, address: 'Alaia Resort, San Pedro'),
  // Belize City Northside
  Atm(name: 'Northside Belize Bank Branch', branch: 'Belize City Northside', lat: 17.5046, lng: -88.1962, address: 'Belize Bank Centre, Coney Drive, Belize City'),
  Atm(name: 'Drive-Thru Northside Branch', branch: 'Belize City Northside', lat: 17.5046, lng: -88.1962, address: 'Belize Bank Centre, Coney Drive'),
  Atm(name: 'Drive-Thru 2 1/2 Miles Northern Highway', branch: 'Belize City Northside', lat: 17.5200, lng: -88.2000, address: '2 1/2 Miles Northern Highway, Belize City'),
  Atm(name: 'Save-U Plaza ATM', branch: 'Belize City Northside', lat: 17.5100, lng: -88.1950, address: 'Save-U Plaza, Belize City'),
  Atm(name: 'Digi St. Thomas Street ATM', branch: 'Belize City Northside', lat: 17.4980, lng: -88.1970, address: 'Digi, St. Thomas Street, Belize City'),
  Atm(name: 'North Gas Station Ladyville ATM', branch: 'Belize City Northside', lat: 17.5500, lng: -88.2900, address: 'North Gas Station, Ladyville'),
  Atm(name: 'PGIA Airport ATM', branch: 'Belize City Northside', lat: 17.5390, lng: -88.3080, address: 'Philip S.W. Goldson International Airport, Ladyville'),
  // Belize City Market Square
  Atm(name: 'Belize City Market Square Branch', branch: 'Belize City Market Square', lat: 17.4945, lng: -88.1871, address: '60 Market Square, Belize City'),
  Atm(name: 'Market Square ATM 2', branch: 'Belize City Market Square', lat: 17.4945, lng: -88.1871, address: '60 Market Square, Belize City'),
  Atm(name: 'Business Banking Center Albert Street ATM', branch: 'Belize City Market Square', lat: 17.4970, lng: -88.1900, address: 'Business Banking Center, Albert Street, Belize City'),
  Atm(name: 'Uno Gas Station Bel China ATM', branch: 'Belize City Market Square', lat: 17.4900, lng: -88.1950, address: 'Uno Gas Station (Bel China), Belize City'),
  Atm(name: 'San Pedro Belize Express Marine Terminal ATM', branch: 'Belize City Market Square', lat: 17.4950, lng: -88.1860, address: 'San Pedro Belize Express Marine Terminal, Belize City'),
  Atm(name: 'Radisson Ft. George Hotel ATM', branch: 'Belize City Market Square', lat: 17.5000, lng: -88.1850, address: 'Radisson Ft. George Hotel & Marina, Belize City'),
  Atm(name: 'San Cas Plaza ATM', branch: 'Belize City Market Square', lat: 17.4980, lng: -88.1960, address: 'San Cas Plaza, Belize City'),
  Atm(name: 'BTL St Thomas Street ATM', branch: 'Belize City Market Square', lat: 17.4980, lng: -88.1970, address: 'BTL, St Thomas Street, Belize City'),
  // San Ignacio
  Atm(name: 'San Ignacio Belize Bank Branch', branch: 'San Ignacio', lat: 17.1586, lng: -89.0700, address: '21 Burns Avenue, San Ignacio Town'),
  Atm(name: 'Uno Gas Station San Ignacio ATM', branch: 'San Ignacio', lat: 17.1586, lng: -89.0700, address: 'Uno Gas Station, San Ignacio Town'),
  Atm(name: 'C P Gas Station Santa Elena ATM', branch: 'San Ignacio', lat: 17.1500, lng: -89.0600, address: 'C P Gas Station, Santa Elena Town'),
  Atm(name: 'Benque Viejo Cable Vision Office ATM', branch: 'San Ignacio', lat: 17.0750, lng: -89.1400, address: 'Churchill Street, Benque Viejo Town'),
  Atm(name: 'Caribbean Tires Spanish Lookout ATM', branch: 'San Ignacio', lat: 17.2000, lng: -88.9500, address: 'Caribbean Tires, Spanish Lookout'),
  // Belmopan
  Atm(name: 'Belmopan Belize Bank Branch', branch: 'Belmopan', lat: 17.2512, lng: -88.7749, address: 'Cor. Constitution and Melhado Drive, Belmopan'),
  Atm(name: 'Belmopan Price Centre Road ATM', branch: 'Belmopan', lat: 17.2485, lng: -88.7618, address: 'Price Centre Road, Belmopan'),
  // Dangriga
  Atm(name: 'Dangriga Belize Bank Branch', branch: 'Dangriga', lat: 16.9675, lng: -88.2257, address: '2484 Ecumenical Dr, Dangriga'),
  // Independence
  Atm(name: 'Independence Belize Bank Branch', branch: 'Independence', lat: 16.7186, lng: -88.3950, address: 'Independence Village'),
  // Punta Gorda
  Atm(name: 'Punta Gorda Belize Bank Branch', branch: 'Punta Gorda', lat: 16.0983, lng: -88.8094, address: 'Punta Gorda Town'),
];
